"""任务状态机与重试/预算策略。

状态：``QUEUED → RUNNING → {OK, FAILED, TIMEOUT, CANCELLED}``。

重试规则继承 bridge 的既有教训（issue I1：超时后原样重试只会翻倍等待）：

* 可重试一次：``BMA_SERVER_EXITED`` / ``BMA_SERVER_START_TIMEOUT`` / ``BMA_AUTH``
* 不重试：``BMA_TIMEOUT`` / ``BMA_SPEC_INVALID`` / ``BMA_CANCELLED``
* 只有在任务显式声明 ``retry_on_timeout_with`` 时，才用更小的预算重试一次
"""

from __future__ import annotations

import time
from dataclasses import dataclass, field
from typing import Any

from .errors import BmaError


@dataclass
class Task:
    """一次可重试的 RPC 任务。"""

    method: str
    params: dict = field(default_factory=dict)
    name: str = ""
    timeout_s: float | None = None
    max_attempts: int = 2
    #: 超时后是否用缩减后的预算再试一次（默认关闭，与 bridge 语义一致）
    retry_on_timeout_with: float | None = None
    run_dir: str | None = None
    #: 依赖的任务名（DAG 调度用）；上游失败则本任务被标记 SKIPPED
    depends_on: list[str] = field(default_factory=list)

    def label(self) -> str:
        return self.name or self.method


@dataclass
class TaskResult:
    ok: bool
    task: Task
    result: Any = None
    elapsed_ms: float = 0.0
    wall_ms: float = 0.0
    attempts: int = 0
    error: dict | None = None
    state: str = "QUEUED"

    def to_dict(self) -> dict:
        return {
            "ok": self.ok,
            "name": self.task.label(),
            "method": self.task.method,
            "attempts": self.attempts,
            "elapsed_ms": self.elapsed_ms,
            "wall_ms": self.wall_ms,
            "state": self.state,
            "error": self.error,
        }


def run_task(client, task: Task) -> TaskResult:
    """在一个 client 上执行任务（含重试策略）。"""
    started = time.monotonic()
    attempt = 0
    timeout = task.timeout_s
    last_error: BmaError | None = None

    while attempt < max(1, task.max_attempts):
        attempt += 1
        try:
            payload = client.call(task.method, task.params, timeout_s=timeout, run_dir=task.run_dir)
            return TaskResult(
                ok=True,
                task=task,
                result=payload.get("result"),
                elapsed_ms=float(payload.get("elapsed_ms") or 0.0),
                wall_ms=(time.monotonic() - started) * 1000.0,
                attempts=attempt,
                state="OK",
            )
        except BmaError as exc:
            last_error = exc
            if exc.code == "BMA_TIMEOUT" and task.retry_on_timeout_with:
                timeout = float(task.retry_on_timeout_with)
                task.retry_on_timeout_with = None  # 只降级一次
                continue
            if exc.retryable and attempt < task.max_attempts:
                continue
            state = "TIMEOUT" if exc.code == "BMA_TIMEOUT" else "FAILED"
            if exc.code == "BMA_CANCELLED":
                state = "CANCELLED"
            return TaskResult(
                ok=False,
                task=task,
                wall_ms=(time.monotonic() - started) * 1000.0,
                attempts=attempt,
                error=exc.to_dict(),
                state=state,
            )

    return TaskResult(  # pragma: no cover - 逻辑上不可达
        ok=False,
        task=task,
        wall_ms=(time.monotonic() - started) * 1000.0,
        attempts=attempt,
        error=(last_error.to_dict() if last_error else {"code": "BMA_ERROR"}),
        state="FAILED",
    )


def summarize(results: list[TaskResult]) -> dict:
    """聚合统计，给 CLI/报告用。"""
    n = len(results)
    ok = sum(1 for r in results if r.ok)
    by_state: dict[str, int] = {}
    for r in results:
        by_state[r.state] = by_state.get(r.state, 0) + 1
    walls = sorted(r.wall_ms for r in results)
    elapseds = sorted(r.elapsed_ms for r in results if r.ok)

    def _pct(values: list[float], q: float) -> float:
        if not values:
            return 0.0
        idx = min(len(values) - 1, max(0, int(round(q * (len(values) - 1)))))
        return values[idx]

    return {
        "n": n,
        "ok": ok,
        "failed": n - ok,
        "by_state": by_state,
        "wall_ms_p50": _pct(walls, 0.5),
        "wall_ms_p95": _pct(walls, 0.95),
        "elapsed_ms_p50": _pct(elapseds, 0.5),
        "attempts_total": sum(r.attempts for r in results),
    }


__all__ = ["Task", "TaskResult", "run_task", "summarize"]
