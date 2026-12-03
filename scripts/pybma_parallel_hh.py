"""业务级并行业回归：对真实模型做参数扫描（随机 HH 的 I_app 扫描）。

验证的不是"能不能跑"，而是**池化在真实负载下是否真的省时间、且结果与串行一致**：

1. 串行：1 个工作区跑完 K 个参数点
2. 并行：n 个工作区跑同一批参数点
3. 校验：同参数的输出摘要（final/min/max）必须在串行与并行间逐位一致

    python scripts/pybma_parallel_hh.py --spec <spec.json> --n 4 --values 0,2,4,6,8,10,12,14
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from pybma.pool import MatlabPool  # noqa: E402


def _summary(result: dict) -> dict:
    """从 model.simulate 的返回里取稳定可比的摘要（final/min/max 按输出 id 索引）。"""
    if not isinstance(result, dict):
        return {}
    keys = ("final", "min", "max")
    got = {k: result.get(k) for k in keys if result.get(k) is not None}
    if got:
        return got
    for key in ("output_summary", "outputSummary"):
        if isinstance(result.get(key), dict):
            return result[key]
    return {}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--spec", required=True)
    ap.add_argument("--param", default="I_app")
    ap.add_argument("--values", default="0,2,4,6,8,10,12,14")
    ap.add_argument("--n", type=int, default=4)
    ap.add_argument("--work-root", default=str(ROOT / ".pybma-hh"))
    ap.add_argument("--timeout", type=float, default=600.0)
    ap.add_argument("--debug", action="store_true")
    args = ap.parse_args()

    values = [float(v) for v in args.values.split(",") if v.strip()]
    spec = str(Path(args.spec).resolve())
    calls = [{**{k: v for k, v in {"spec_path": spec}.items()},
              "options": {"param_overrides": {args.param: v}}} for v in values]

    pool = MatlabPool(
        args.work_root, n=args.n, project_root=ROOT, call_timeout_s=args.timeout
    )
    try:
        t0 = time.monotonic()
        pool.warmup()
        boot_s = time.monotonic() - t0
        print(f"[boot] {args.n} 台服务器并行冷启动 {boot_s:.1f}s", flush=True)

        # ---- 预热：每台各跑一次并丢弃 ----
        # MATLAB 首次执行同一 ODE 有 JIT/编译开销（实测 7.3s vs 稳态 1.9s），
        # 不预热会把"编译"算进串行基线，得出虚假加速比。
        t0 = time.monotonic()
        pool.map("model.simulate", calls[: args.n] if len(calls) >= args.n else calls,
                 timeout_s=args.timeout)
        warm_s = time.monotonic() - t0
        print(f"[warm] {min(len(calls), args.n)} 次预热 {warm_s:.1f}s（不计入对比）", flush=True)

        # ---- 串行基线：只用第 1 台 ----
        serial = []
        t0 = time.monotonic()
        for params in calls:
            serial.append(pool.clients[0].call("model.simulate", params, timeout_s=args.timeout))
        serial_s = time.monotonic() - t0
        print(f"[serial] {len(calls)} 次仿真 {serial_s:.1f}s", flush=True)

        if args.debug:
            print("[debug] result keys:", sorted((serial[0].get("result") or {}).keys()))

        # ---- 并行 ----
        t0 = time.monotonic()
        parallel = pool.map("model.simulate", calls, timeout_s=args.timeout)
        parallel_s = time.monotonic() - t0
        print(f"[parallel] {len(calls)} 次仿真 {parallel_s:.1f}s  "
              f"(speedup {serial_s / parallel_s:.2f}x)", flush=True)

        # ---- 一致性：同参数摘要必须逐位相同 ----
        comparable = bool(_summary(serial[0].get("result") or {}))
        mismatches = []
        for v, a, b in zip(values, serial, parallel):
            sa, sb = _summary(a.get("result") or {}), _summary(b.get("result") or {})
            if sa != sb:
                mismatches.append({"value": v, "serial": sa, "parallel": sb})
        if not comparable:
            print("[warn] 返回里没有可比摘要，跳过一致性判定", flush=True)

        out = {
            "ok": not mismatches and comparable,
            "spec": spec,
            "sweep": {args.param: values},
            "n_workers": args.n,
            "boot_s": round(boot_s, 2),
            "warm_s": round(warm_s, 2),
            "serial_s": round(serial_s, 2),
            "parallel_s": round(parallel_s, 2),
            "speedup": round(serial_s / parallel_s, 2),
            "per_call_serial_ms": [round(x.get("elapsed_ms") or 0, 0) for x in serial],
            "determinism": (
                "identical" if comparable and not mismatches
                else f"{len(mismatches)} mismatch" if comparable
                else "summary-unavailable"
            ),
            "mismatches": mismatches[:3],
        }
        print(json.dumps(out, ensure_ascii=False, indent=2))
        return 0 if out["ok"] else 1
    finally:
        pool.close(stop_servers=True)


if __name__ == "__main__":
    raise SystemExit(main())
