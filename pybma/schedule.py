"""耗时预测与派发顺序（LPT）。

实测动机（0.19.0 的两组数据）：

* 均衡批任务（HH 参数扫描 8 点）：4 工作区 **2.74×**；
* 长尾批任务（4 个不同拟合，goodwin 单次 163 s）：只有 **1.29×**，Amdahl 上界 1.34×。

所以"开几个 worker"和"按什么顺序派"要由**预测耗时**决定，而不是拍脑袋。
本模块提供三件事：

1. ``CostModel``：从历史台账（journal JSONL）学每个任务的耗时；三级回退
   （精确参数签名 → 同方法中位数 → 全局中位数 → 默认值）；
2. ``lpt_order``：按预测耗时降序派发（Longest Processing Time first），
   让长任务尽早占住 worker，缩短尾部空闲；
3. ``makespan``：用堆模拟"空闲 worker 取下一个任务"的过程，给出给定 n 的预测完工时间，
   供 ``pybma plan --tasks`` 直接比较 n=1..N。

注意：LPT 是启发式，不保证最优；本模块只报告**预测**，不声称实测加速。
"""

from __future__ import annotations

import hashlib
import heapq
import json
import os
import statistics
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable

DEFAULT_MS = 5000.0


def params_key(params: dict | None) -> str:
    """参数签名：method + 8 位哈希，用来做"同一调用"的精确匹配。"""
    payload = json.dumps(params or {}, sort_keys=True, ensure_ascii=False, default=str)
    return hashlib.sha1(payload.encode("utf-8")).hexdigest()[:8]


@dataclass
class CostModel:
    """从历史记录学耗时。"""

    exact: dict[str, list[float]] = field(default_factory=dict)
    by_method: dict[str, list[float]] = field(default_factory=dict)
    global_samples: list[float] = field(default_factory=list)

    # -- 学习 -------------------------------------------------------------
    def observe(self, method: str, key: str, elapsed_ms: float) -> None:
        if not elapsed_ms or elapsed_ms <= 0:
            return
        self.exact.setdefault(f"{method}:{key}", []).append(float(elapsed_ms))
        self.by_method.setdefault(method, []).append(float(elapsed_ms))
        self.global_samples.append(float(elapsed_ms))

    @classmethod
    def from_rows(cls, rows: Iterable[dict]) -> "CostModel":
        model = cls()
        for row in rows:
            if not row.get("ok", True):
                continue
            method = str(row.get("method") or "")
            ms = row.get("elapsed_ms")
            if not method or ms is None:
                continue
            key = str(row.get("params_key") or "")
            model.observe(method, key, float(ms))
        return model

    @classmethod
    def from_jsonl(cls, paths: Iterable[str | os.PathLike]) -> "CostModel":
        rows: list[dict] = []
        for p in paths:
            path = Path(p)
            if not path.is_file():
                continue
            for line in path.read_text(encoding="utf-8").splitlines():
                line = line.strip()
                if not line:
                    continue
                try:
                    rows.append(json.loads(line))
                except ValueError:
                    continue
        return cls.from_rows(rows)

    # -- 预测 -------------------------------------------------------------
    def predict(self, method: str, key: str = "") -> tuple[float, str]:
        """返回 ``(预测毫秒, 依据)``；依据用于报告"这条估计有多可信"。"""
        hit = self.exact.get(f"{method}:{key}")
        if hit:
            return statistics.median(hit), "exact"
        hit = self.by_method.get(method)
        if hit:
            return statistics.median(hit), "method-median"
        if self.global_samples:
            return statistics.median(self.global_samples), "global-median"
        return DEFAULT_MS, "default"

    def coverage(self) -> dict:
        return {
            "known_calls": len(self.global_samples),
            "methods": sorted(self.by_method),
            "exact_keys": len(self.exact),
        }


def inner_workers(params: dict | None) -> int:
    """估计"一次调用内部"会用几个核（用于避免多层并行超订）。

    - ``options.parallel = "off"`` 或无 → 1
    - 数字 N → N
    - ``auto`` + 有 ``cases`` → min(len(cases), 8)（内核默认上限 8）
    - ``auto`` + 无 cases（拟合多起点）→ 4（受 early_stop_min_starts 限制）
    """
    opts = (params or {}).get("options") or {}
    mode = opts.get("parallel")
    if mode in (None, "", "off", "OFF", False):
        return 1
    if isinstance(mode, (int, float)) and not isinstance(mode, bool):
        return max(1, int(mode))
    if isinstance(mode, str):
        low = mode.strip().lower()
        if low == "off":
            return 1
        if low.isdigit():
            return max(1, int(low))
    cases = (params or {}).get("cases") or []
    if cases:
        return max(1, min(len(cases), 8))
    return 4


def lpt_order(tasks: list[Any], model: CostModel) -> list[Any]:
    """按预测耗时降序（LPT）。同耗时保持原相对顺序（稳定）。"""
    def cost(task: Any) -> float:
        return model.predict(task.method, params_key(getattr(task, "params", {})))[0]

    return sorted(tasks, key=cost, reverse=True)


def makespan(durations: Iterable[float], n: int) -> float:
    """用堆模拟"空闲 worker 取下一个任务"的完工时间。"""
    if n < 1:
        raise ValueError("n 至少为 1")
    slots = [0.0] * n
    heapq.heapify(slots)
    for d in durations:
        t = heapq.heappop(slots)
        heapq.heappush(slots, t + max(0.0, float(d)))
    return max(slots) if slots else 0.0


def plan_batch(tasks: list[Any], model: CostModel, n_max: int = 8) -> dict:
    """给出 n=1..n_max 的预测完工时间（FIFO vs LPT）与建议的 n。"""
    predicted = []
    for t in tasks:
        ms, basis = model.predict(t.method, params_key(getattr(t, "params", {})))
        predicted.append({"name": t.label(), "method": t.method, "pred_ms": round(ms, 1), "basis": basis})

    fifo_durations = [p["pred_ms"] for p in predicted]
    lpt_durations = [
        model.predict(t.method, params_key(getattr(t, "params", {})))[0]
        for t in lpt_order(tasks, model)
    ]

    rows = []
    for n in range(1, max(1, n_max) + 1):
        rows.append(
            {
                "n": n,
                "fifo_makespan_s": round(makespan(fifo_durations, n) / 1000.0, 2),
                "lpt_makespan_s": round(makespan(lpt_durations, n) / 1000.0, 2),
            }
        )

    inners = [inner_workers(getattr(t, "params", {})) for t in tasks]
    max_inner = max(inners) if inners else 1
    try:
        cores = os.cpu_count() or 1
    except Exception:  # noqa: BLE001
        cores = 1
    suggested = max(1, min(int(n_max), cores // max_inner)) if max_inner > 1 else None

    best = min(rows, key=lambda r: (r["lpt_makespan_s"], r["n"]))
    # 边际收益：再加一个 worker 的改善不足 5% 就不值得多占 1.5–3 GB
    plateau = None
    for prev, cur in zip(rows, rows[1:]):
        gain = (prev["lpt_makespan_s"] - cur["lpt_makespan_s"]) / max(prev["lpt_makespan_s"], 1e-9)
        if gain < 0.05:
            plateau = cur["n"] - 1
            break

    return {
        "n_tasks": len(tasks),
        "tasks": predicted,
        "table": rows,
        "best_n": best["n"],
        "best_lpt_makespan_s": best["lpt_makespan_s"],
        "fifo_makespan_at_best_s": [r for r in rows if r["n"] == best["n"]][0]["fifo_makespan_s"],
        "plateau_n": plateau,
        "inner_workers_max": max_inner,
        "suggested_processes": suggested,
        "oversubscription_warning": (
            f"任务内部已并行（最多 {max_inner} 个 worker），"
            f"进程数建议不超过 {suggested}（{cores} 核）"
            if max_inner > 1 else None
        ),
        "note": "预测基于历史台账；无历史时用默认 5 s，仅作排序参考，不代表实测加速。",
    }


__all__ = ["CostModel", "params_key", "lpt_order", "makespan", "plan_batch"]
