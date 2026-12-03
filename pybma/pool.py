"""并发池：N 个隔离工作区 × N 个 MATLAB 服务器。

为什么要"一工作区一服务器"：MATLAB 的 ``addpath``、``prefdir``、``clear functions``
都是**进程级全局状态**（自定义速率 ``kind:"matlab"`` 会把外部函数目录挂进路径），
共享进程会让任务之间互相污染。隔离的代价是内存：每个 MATLAB 约 1.5–3 GB。

并发度参考：``n ≈ (可用内存 − 4 GB) / 3 GB``，16 GB 机器取 4。
"""

from __future__ import annotations

import os
import queue
import threading
from concurrent.futures import Future, ThreadPoolExecutor
from pathlib import Path
from typing import Any, Iterable, Sequence

from .client import MatlabClient


class MatlabPool:
    """把一个调用分派到空闲的服务器上执行。"""

    def __init__(
        self,
        work_root: str | os.PathLike,
        n: int = 2,
        project_root: str | os.PathLike | None = None,
        server_subdir: str = "server",
        startup_timeout_s: float = 300.0,
        call_timeout_s: float = 600.0,
        verbose: bool = False,
        work_dir_names: Sequence[str] | None = None,
    ) -> None:
        if n < 1:
            raise ValueError("n 至少为 1")
        self.work_root = Path(work_root).resolve()
        self.work_root.mkdir(parents=True, exist_ok=True)
        names = list(work_dir_names or [f"w{i}" for i in range(n)])
        if len(names) != n:
            raise ValueError("work_dir_names 的数量必须等于 n")

        self.clients: list[MatlabClient] = [
            MatlabClient(
                self.work_root / name,
                project_root=project_root,
                server_subdir=server_subdir,
                startup_timeout_s=startup_timeout_s,
                call_timeout_s=call_timeout_s,
                verbose=verbose,
            )
            for name in names
        ]
        self._slots: queue.Queue[int] = queue.Queue()
        for i in range(n):
            self._slots.put(i)
        self._executor = ThreadPoolExecutor(max_workers=n, thread_name_prefix="pybma")
        self._lock = threading.Lock()
        self._closed = False

    # -- 单个任务 ---------------------------------------------------------
    def submit(
        self,
        method: str,
        params: dict | None = None,
        timeout_s: float | None = None,
        run_dir: str | None = None,
    ) -> Future:
        if self._closed:
            raise RuntimeError("池已关闭")
        idx = self._slots.get()  # 阻塞直到有空闲服务器
        client = self.clients[idx]

        def _run() -> dict:
            try:
                return client.call(method, params or {}, timeout_s=timeout_s, run_dir=run_dir)
            finally:
                self._slots.put(idx)

        return self._executor.submit(_run)

    def call(
        self,
        method: str,
        params: dict | None = None,
        timeout_s: float | None = None,
        run_dir: str | None = None,
    ) -> dict:
        return self.submit(method, params, timeout_s=timeout_s, run_dir=run_dir).result()

    def submit_task(self, task):
        """提交一个 ``tasks.Task``（含重试策略），返回 Future[TaskResult]。"""
        from .tasks import run_task  # 局部导入，避免循环

        if self._closed:
            raise RuntimeError("池已关闭")
        idx = self._slots.get()
        client = self.clients[idx]

        def _run():
            try:
                return run_task(client, task)
            finally:
                self._slots.put(idx)

        return self._executor.submit(_run)

    # -- 批量 -------------------------------------------------------------
    def map(
        self,
        method: str,
        params_list: Iterable[dict],
        timeout_s: float | None = None,
    ) -> list[dict]:
        """按提交顺序返回结果；任一失败会抛出对应 BmaError。"""
        futures = [self.submit(method, p, timeout_s=timeout_s) for p in params_list]
        return [f.result() for f in futures]

    def map_settled(
        self,
        method: str,
        params_list: Iterable[dict],
        timeout_s: float | None = None,
    ) -> list[dict]:
        """不抛异常的版本：每项返回 ``{"ok":bool, "result"/"error"}``。"""
        futures = [self.submit(method, p, timeout_s=timeout_s) for p in params_list]
        out: list[dict] = []
        for f in futures:
            try:
                out.append({"ok": True, **f.result()})
            except Exception as exc:  # noqa: BLE001 - 逐项隔离失败
                out.append({"ok": False, "error": str(exc)})
        return out

    # -- 运维 -------------------------------------------------------------
    def warmup(self) -> list[dict]:
        """并行冷启动所有服务器（每台 20–120 s，串行会很痛）。"""
        futures = [self._executor.submit(c.ensure_server) for c in self.clients]
        return [f.result() for f in futures]

    def health(self) -> list[dict]:
        return [c.health() for c in self.clients]

    def close(self, stop_servers: bool = False) -> None:
        if self._closed:
            return
        self._closed = True
        self._executor.shutdown(wait=True, cancel_futures=False)
        if stop_servers:
            for c in self.clients:
                try:
                    c.stop()
                except Exception:  # noqa: BLE001
                    pass

    def __enter__(self) -> "MatlabPool":
        return self

    def __exit__(self, *exc: Any) -> None:
        self.close()

    def __len__(self) -> int:
        return len(self.clients)


__all__ = ["MatlabPool"]
