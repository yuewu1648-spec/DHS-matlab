"""单个 MATLAB 服务器客户端（对应 bridge/lib/bridge-client.js 的 Python 版）。

职责边界：只负责"把调用可靠地送到 MATLAB 并拿回结果"，不含科学语义。
一个 client 绑定一个 ``work_dir``（一个工作区最多一个 server 进程），
调用在 client 内串行 —— MATLAB 侧本来就是单线程处理 inbox。
"""

from __future__ import annotations

import os
import secrets
import subprocess
import time
from pathlib import Path
from typing import Any

from . import PROTOCOL_SCHEMA
from .errors import BmaError, BmaServerError, BmaTimeout
from .telemetry import EventLog
from .protocol import (
    atomic_write_json,
    ensure_layout,
    kill_tree,
    pid_alive,
    read_json,
    remove_quietly,
    server_root,
    tail,
)

_DEFAULT_MATLAB = r"C:\Program Files\MATLAB\R2024a\bin\matlab.exe"
_NO_WINDOW = 0x08000000 if os.name == "nt" else 0


def _mstr(value: str) -> str:
    """MATLAB 单引号字符串字面量。"""
    return "'" + str(value).replace("'", "''") + "'"


class MatlabClient:
    """一个工作区、一个 MATLAB 服务器进程。"""

    def __init__(
        self,
        work_dir: str | os.PathLike,
        project_root: str | os.PathLike | None = None,
        server_subdir: str = "server",
        matlab_exe: str | None = None,
        startup_timeout_s: float = 300.0,
        call_timeout_s: float = 600.0,
        poll_s: float = 0.06,
        verbose: bool = False,
        events_path: str | os.PathLike | None = None,
    ) -> None:
        self.work_dir = Path(work_dir).resolve()
        self.project_root = (
            Path(project_root).resolve()
            if project_root
            else Path(__file__).resolve().parents[1]
        )
        self.server_subdir = server_subdir
        self.matlab_exe = matlab_exe or os.environ.get("BMA_MATLAB_EXE") or _DEFAULT_MATLAB
        self.startup_timeout_s = float(startup_timeout_s)
        self.call_timeout_s = float(call_timeout_s)
        self.poll_s = float(poll_s)
        self.verbose = verbose
        self.events = EventLog(events_path) if events_path else None

        self.srv = server_root(self.work_dir, server_subdir)
        self.token = secrets.token_hex(16)
        self._proc: subprocess.Popen | None = None
        self._owns_server = False

    # -- 基本路径 ---------------------------------------------------------
    @property
    def _state_file(self) -> Path:
        return self.srv / "state.json"

    @property
    def _inbox(self) -> Path:
        return self.srv / "inbox"

    @property
    def _outbox(self) -> Path:
        return self.srv / "outbox"

    @property
    def _log_file(self) -> Path:
        return self.srv / "matlab-stdout.log"

    # -- 状态 -------------------------------------------------------------
    def state(self) -> dict | None:
        st = read_json(self._state_file)
        if not isinstance(st, dict):
            return None
        return st

    def is_running(self) -> bool:
        st = self.state()
        return bool(st and st.get("pid") and pid_alive(int(st["pid"])))

    def health(self) -> dict:
        st = self.state() or {}
        pid = int(st.get("pid") or 0)
        return {
            "work_dir": str(self.work_dir),
            "server_dir": str(self.srv),
            "running": bool(pid and pid_alive(pid)),
            "pid": pid or None,
            "token_matches": st.get("token") == self.token,
            "busy": st.get("busy"),
            "current_call": st.get("current_call"),
            "queue_depth": st.get("queue_depth"),
            "heartbeat": st.get("heartbeat"),
            "matlab_version": st.get("matlab_version"),
            "agent_version": st.get("agent_version"),
            "owns_server": self._owns_server,
        }

    # -- 生命周期 ---------------------------------------------------------
    def ensure_server(self, allow_spawn: bool = True) -> dict:
        """确保有可用服务器；已存在且存活则直接 attach（并复用它的 token）。"""
        st = self.state()
        if st and st.get("pid") and pid_alive(int(st["pid"])) and st.get("running", True):
            self.token = str(st.get("token") or self.token)
            return st
        if not allow_spawn:
            raise BmaServerError(
                "BMA_SERVER_ABSENT",
                f"{self.work_dir} 没有存活的 MATLAB 服务器；未允许自动启动。",
            )
        return self._spawn()

    def _spawn(self) -> dict:
        ensure_layout(self.srv)
        self.work_dir.mkdir(parents=True, exist_ok=True)

        tmp_root = self.work_dir / ".tmp" / f"{self.server_subdir}-server"
        pref = tmp_root / "pref"
        home = tmp_root / "home"
        for d in (pref, home, tmp_root / "tmp"):
            d.mkdir(parents=True, exist_ok=True)

        env = dict(os.environ)
        env.update(
            {
                "MATLAB_PREFDIR": str(pref),
                "TMP": str(tmp_root / "tmp"),
                "TEMP": str(tmp_root / "tmp"),
                "HOME": str(home),
            }
        )
        matlab_dir = self.project_root / "matlab"
        opts = "" if self.server_subdir == "server" else (
            f", struct('serverSubdir', {_mstr(self.server_subdir)})"
        )
        cmd = (
            f"addpath({_mstr(str(matlab_dir))}); "
            f"bma.server.start({_mstr(str(self.work_dir))}, {_mstr(self.token)}{opts})"
        )
        self.srv.mkdir(parents=True, exist_ok=True)
        log = open(self._log_file, "ab")
        try:
            self._proc = subprocess.Popen(
                [self.matlab_exe, "-batch", cmd],
                cwd=str(self.work_dir),
                env=env,
                stdout=log,
                stderr=log,
                creationflags=_NO_WINDOW,
            )
        finally:
            log.close()
        self._owns_server = True
        self._wait_ready()
        # 新一代服务器不继承上一代的取消标志
        remove_quietly(self.srv / "cancel.flag")
        remove_quietly(self.work_dir / ".bma" / "server" / "cancel.flag")
        return self.state() or {}

    def _wait_ready(self) -> None:
        deadline = time.monotonic() + self.startup_timeout_s
        while time.monotonic() < deadline:
            st = self.state()
            if st and st.get("token") == self.token and st.get("pid") and pid_alive(
                int(st["pid"])
            ):
                return
            if self._proc is not None and self._proc.poll() is not None:
                raise BmaServerError(
                    "BMA_SERVER_START_TIMEOUT",
                    f"MATLAB 服务器在就绪前退出（code={self._proc.returncode}）。\n"
                    f"{tail(self._log_file)}",
                )
            time.sleep(0.15)
        raise BmaServerError(
            "BMA_SERVER_START_TIMEOUT",
            f"MATLAB 服务器 {self.startup_timeout_s:.0f}s 内未就绪。\n{tail(self._log_file)}",
        )

    # -- 调用 -------------------------------------------------------------
    def call(
        self,
        method: str,
        params: dict | None = None,
        timeout_s: float | None = None,
        run_dir: str | None = None,
    ) -> dict:
        """发一次 RPC，返回 ``{"result":..., "elapsed_ms":...}``；失败抛 BmaError。"""
        self.ensure_server()
        st = self.state() or {}
        timeout = float(timeout_s if timeout_s is not None else self.call_timeout_s)
        rpc_id = f"r-{int(time.time() * 1000)}-{secrets.token_hex(4)}"
        # dispatch 读的是 params.run_dir（server/dispatch.m:ensureRun）；
        # 请求信封里的 run_dir 只为与 bridge 语义保持一致。
        params = dict(params or {})
        if run_dir and "run_dir" not in params:
            params["run_dir"] = str(run_dir)
        request = {
            "schema": PROTOCOL_SCHEMA,
            "id": rpc_id,
            "token": self.token,
            "method": method,
            "params": params,
            "work_dir": str(self.work_dir),
            "server_subdir": self.server_subdir,
            "timeout_s": int(max(1, round(timeout))),
        }
        if run_dir:
            request["run_dir"] = str(run_dir)

        req_file = self._inbox / f"{rpc_id}.json"
        res_file = self._outbox / f"{rpc_id}.json"
        atomic_write_json(req_file, request)

        pid = int(st.get("pid") or 0)
        deadline = time.monotonic() + timeout
        missing = 0
        while time.monotonic() < deadline:
            resp = read_json(res_file)
            if isinstance(resp, dict) and resp.get("id") == rpc_id:
                remove_quietly(res_file)
                if resp.get("ok"):
                    if self.events:
                        self.events.emit(
                            "call.ok",
                            method=method,
                            work_dir=str(self.work_dir),
                            rpc_id=rpc_id,
                            elapsed_ms=resp.get("elapsed_ms"),
                        )
                    return {
                        "result": resp.get("result"),
                        "elapsed_ms": resp.get("elapsed_ms"),
                        "rpc_id": rpc_id,
                    }
                err = resp.get("error") or {}
                if self.events:
                    self.events.emit(
                        "call.error",
                        method=method,
                        work_dir=str(self.work_dir),
                        rpc_id=rpc_id,
                        code=err.get("code"),
                        elapsed_ms=resp.get("elapsed_ms"),
                    )
                raise BmaError(
                    str(err.get("code") or "BMA_ERROR"),
                    str(err.get("message") or "MATLAB 返回未知错误"),
                    details=err.get("details"),
                    rpc_id=rpc_id,
                )
            if pid and not pid_alive(pid):
                missing += 1
                if missing > 25:
                    raise BmaServerError(
                        "BMA_SERVER_EXITED",
                        f"MATLAB 服务器在处理 {method} 时退出。\n{tail(self._log_file)}",
                    )
            else:
                missing = 0
            time.sleep(self.poll_s)

        # 超时：杀进程树，不重试（与 bridge 语义一致）
        if self.events:
            self.events.emit(
                "call.timeout",
                method=method,
                work_dir=str(self.work_dir),
                rpc_id=rpc_id,
                timeout_s=timeout,
            )
        kill_tree(pid) if pid else None
        raise BmaTimeout(
            f"{method} 超过 {timeout:.0f}s 未返回；已终止服务器，下次调用会惰性重启。",
            details={"work_dir": str(self.work_dir), "timeout_s": timeout},
            rpc_id=rpc_id,
        )

    # -- 取消 / 停止 -------------------------------------------------------
    def cancel(self, hard: bool = True) -> dict:
        """写协作取消标志；``hard=True`` 时再杀进程树。"""
        self.srv.mkdir(parents=True, exist_ok=True)
        flag = self.srv / "cancel.flag"
        flag.write_text("cancel", encoding="utf-8")
        (self.work_dir / ".bma").mkdir(parents=True, exist_ok=True)
        st = self.state() or {}
        pid = int(st.get("pid") or 0)
        killed = False
        if hard and pid:
            killed = kill_tree(pid)
        return {"cancel_flag": str(flag), "pid": pid or None, "killed": killed}

    def stop(self, timeout_s: float = 10.0) -> dict:
        """优雅停止（``server.stop``），失败则杀进程树。"""
        st = self.state() or {}
        pid = int(st.get("pid") or 0)
        graceful = False
        if pid and pid_alive(pid):
            try:
                self.call("server.stop", {}, timeout_s=timeout_s)
                graceful = True
            except BmaError:
                graceful = False
        if pid and pid_alive(pid):
            kill_tree(pid)
        if self._proc is not None:
            try:
                self._proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                pass
        return {"graceful": graceful, "pid": pid or None}

    def __repr__(self) -> str:  # pragma: no cover - 调试用
        return f"MatlabClient(work_dir={self.work_dir!s}, subdir={self.server_subdir!s})"


__all__ = ["MatlabClient"]
