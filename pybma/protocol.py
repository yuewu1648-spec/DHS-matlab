"""MATLAB 服务器的文件协议（与 matlab/+bma/+server/start.m 严格对应）。

目录布局（``<work_dir>/.bma/<subdir>/``）::

    inbox/<id>.json     请求：{schema,id,token,method,params,work_dir,server_subdir,timeout_s}
    outbox/<id>.json    响应：{id,ok,result|error{code,message,details},elapsed_ms}
    state.json          心跳：{pid,token,work_dir,matlab_version,busy,current_call,...}
    cancel.flag         协作取消标志（服务器在调用间检查）

服务器没有网络端口，全部通过文件交换；这样在 Windows 沙箱下最稳。
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import time
from pathlib import Path
from typing import Any

SCHEMA = "bma.rpc.v1"

#: createflags，避免 Windows 下弹出控制台窗口
_NO_WINDOW = 0x08000000 if os.name == "nt" else 0


def server_root(work_dir: str | os.PathLike, subdir: str = "server") -> Path:
    """``<work_dir>/.bma/<subdir>``。"""
    return Path(work_dir).resolve() / ".bma" / subdir


def ensure_layout(root: Path) -> None:
    for name in ("inbox", "outbox", "done", "claims"):
        (root / name).mkdir(parents=True, exist_ok=True)


def atomic_write_json(path: Path, obj: Any) -> None:
    """先写临时文件再 os.replace，避免 MATLAB 读到半个 JSON。"""
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f"{path.name}.tmp{os.getpid()}")
    tmp.write_text(json.dumps(obj, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp, path)


def read_json(path: Path) -> Any | None:
    """读 JSON；文件不存在/正在被写/解析失败都返回 None（轮询调用方自行重试）。"""
    try:
        return json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def remove_quietly(path: Path) -> None:
    try:
        Path(path).unlink()
    except OSError:
        pass


def tail(path: Path, nbytes: int = 3000) -> str:
    try:
        data = Path(path).read_bytes()[-nbytes:]
        return data.decode("utf-8", errors="replace")
    except OSError:
        return ""


# --------------------------------------------------------------------------
# 进程判活 / 杀进程树
# --------------------------------------------------------------------------
if os.name == "nt":  # pragma: no cover - 平台相关
    import ctypes
    from ctypes import wintypes

    _PROCESS_QUERY_LIMITED_INFORMATION = 0x1000
    _STILL_ACTIVE = 259
    _kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    _kernel32.OpenProcess.restype = ctypes.c_void_p
    _kernel32.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    _kernel32.GetExitCodeProcess.argtypes = [ctypes.c_void_p, ctypes.POINTER(wintypes.DWORD)]
    _kernel32.CloseHandle.argtypes = [ctypes.c_void_p]

    def pid_alive(pid: int) -> bool:
        if not pid or pid <= 0:
            return False
        handle = _kernel32.OpenProcess(_PROCESS_QUERY_LIMITED_INFORMATION, False, int(pid))
        if not handle:
            return False
        try:
            code = wintypes.DWORD()
            if not _kernel32.GetExitCodeProcess(handle, ctypes.byref(code)):
                return False
            return code.value == _STILL_ACTIVE
        finally:
            _kernel32.CloseHandle(handle)

else:  # pragma: no cover
    def pid_alive(pid: int) -> bool:
        if not pid or pid <= 0:
            return False
        try:
            os.kill(int(pid), 0)
        except ProcessLookupError:
            return False
        except PermissionError:
            return True
        return True


def kill_tree(pid: int, wait_s: float = 5.0) -> bool:
    """杀掉进程树（``taskkill /T /F``），返回是否在 ``wait_s`` 内退出。"""
    if not pid_alive(pid):
        return True
    try:
        if os.name == "nt":
            subprocess.run(
                ["taskkill", "/PID", str(int(pid)), "/T", "/F"],
                capture_output=True,
                creationflags=_NO_WINDOW,
                timeout=max(3.0, wait_s),
            )
        else:  # pragma: no cover
            os.kill(int(pid), 9)
    except (OSError, subprocess.SubprocessError):
        pass
    deadline = time.monotonic() + wait_s
    while time.monotonic() < deadline:
        if not pid_alive(pid):
            return True
        time.sleep(0.05)
    return not pid_alive(pid)


def wait_until(predicate, timeout_s: float, poll_s: float = 0.06) -> bool:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        if predicate():
            return True
        time.sleep(poll_s)
    return False


def python_exe() -> str:
    return sys.executable


__all__ = [
    "SCHEMA",
    "server_root",
    "ensure_layout",
    "atomic_write_json",
    "read_json",
    "remove_quietly",
    "tail",
    "pid_alive",
    "kill_tree",
    "wait_until",
]
