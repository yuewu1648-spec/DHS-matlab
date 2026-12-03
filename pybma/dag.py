"""任务依赖（DAG）：拓扑调度 + 失败传播。

真实建模流程很少是平铺的一串调用，而是有依赖的：

    literature.ingest → spec.validate → model.build → fit.estimate → report.build

平铺执行有两个问题：
1. 下游要等上游，但调度器不知道，只能靠人工把清单排好；
2. 上游失败后下游照样跑，白烧几分钟（一次 goodwin 拟合 163 s）。

本模块给出：``validate``（环/未知依赖）、``topo_order``（稳定拓扑序）、
``run_dag``（就绪即派发 + 上游失败则下游标记 SKIPPED 而不是硬跑）。

失败传播语义是**保守**的：只有显式声明 ``depends_on`` 才传播；没有依赖的任务照常执行。
"""

from __future__ import annotations

import concurrent.futures as cf
from typing import Any

from .schedule import CostModel, params_key
from .tasks import TaskResult


class DagError(ValueError):
    """依赖图非法（环、未知依赖、重名）。"""


def validate(tasks: list[Any]) -> dict[str, Any]:
    """校验依赖图，返回 name → Task 映射。"""
    by_name: dict[str, Any] = {}
    for t in tasks:
        name = t.label()
        if name in by_name:
            raise DagError(f"任务重名：{name}（DAG 依赖按 name 解析，必须唯一）")
        by_name[name] = t
    for t in tasks:
        for dep in getattr(t, "depends_on", []) or []:
            if dep not in by_name:
                raise DagError(f"任务 {t.label()} 依赖了不存在的任务 {dep}")
    # 环检测（DFS 三色）
    WHITE, GRAY, BLACK = 0, 1, 2
    color = {name: WHITE for name in by_name}

    def visit(name: str, path: list[str]) -> None:
        if color[name] == GRAY:
            cyc = " → ".join(path + [name])
            raise DagError(f"依赖存在环：{cyc}")
        if color[name] == BLACK:
            return
        color[name] = GRAY
        for dep in getattr(by_name[name], "depends_on", []) or []:
            visit(dep, path + [name])
        color[name] = BLACK

    for name in by_name:
        visit(name, [])
    return by_name


def topo_order(tasks: list[Any]) -> list[Any]:
    """稳定拓扑序：同一层内保持输入顺序。"""
    by_name = validate(tasks)
    ordered: list[Any] = []
    done: set[str] = set()
    remaining = list(tasks)
    while remaining:
        progressed = False
        for t in list(remaining):
            deps = getattr(t, "depends_on", []) or []
            if all(d in done for d in deps):
                ordered.append(t)
                done.add(t.label())
                remaining.remove(t)
                progressed = True
        if not progressed:  # pragma: no cover - validate 已排除环
            raise DagError("无法推进拓扑排序（存在环）")
    return ordered


def _skipped(task: Any, reason: str, upstream: list[str] | None = None) -> TaskResult:
    return TaskResult(
        ok=False,
        task=task,
        state="SKIPPED",
        attempts=0,
        error={
            "code": "PYBMA_UPSTREAM_FAILED",
            "message": reason,
            "upstream": upstream or [],
        },
    )


def run_dag(
    pool: Any,
    tasks: list[Any],
    model: CostModel | None = None,
    max_workers: int | None = None,
    on_result=None,
) -> list[TaskResult]:
    """按依赖执行；上游失败 → 下游 SKIPPED（不执行）。返回按完成顺序的结果。"""
    validate(tasks)
    model = model or CostModel()
    n = max_workers or len(pool)
    pending = list(tasks)
    inflight: dict[cf.Future, Any] = {}
    results: dict[str, TaskResult] = {}
    finished: list[TaskResult] = []

    def cost(task: Any) -> float:
        return model.predict(task.method, params_key(getattr(task, "params", {})))[0]

    while pending or inflight:
        # 1) 失败传播：任一依赖失败/跳过 → 本任务跳过
        changed = True
        while changed:
            changed = False
            for t in list(pending):
                deps = getattr(t, "depends_on", []) or []
                bad = [d for d in deps if d in results and not results[d].ok]
                if bad:
                    res = _skipped(t, f"上游未成功：{', '.join(bad)}", bad)
                    results[t.label()] = res
                    finished.append(res)
                    pending.remove(t)
                    changed = True
                    if on_result:
                        on_result(res)

        # 2) 就绪任务按预测耗时降序派发
        ready = [
            t for t in pending
            if all(d in results and results[d].ok for d in (getattr(t, "depends_on", []) or []))
        ]
        ready.sort(key=cost, reverse=True)
        while ready and len(inflight) < n:
            t = ready.pop(0)
            pending.remove(t)
            inflight[pool.submit_task(t)] = t

        if not inflight:
            # 没有能跑的也没有在跑的：剩下的依赖永远不满足（理论上 validate 已挡掉）
            for t in pending:
                res = _skipped(t, "依赖无法满足")
                results[t.label()] = res
                finished.append(res)
                if on_result:
                    on_result(res)
            break

        done, _ = cf.wait(list(inflight), return_when=cf.FIRST_COMPLETED)
        for fut in done:
            task = inflight.pop(fut)
            try:
                res = fut.result()
            except Exception as exc:  # noqa: BLE001 - 单任务异常不拖垮整图
                res = TaskResult(ok=False, task=task, state="FAILED",
                                 error={"code": "PYBMA_TASK_ERROR", "message": str(exc)})
            results[task.label()] = res
            finished.append(res)
            if on_result:
                on_result(res)

    return finished


__all__ = ["validate", "topo_order", "run_dag", "DagError"]
