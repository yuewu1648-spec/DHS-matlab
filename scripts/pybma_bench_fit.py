"""拟合并行回归 + 崩溃恢复回归。

A. **拟合并行**：4 个独立拟合（enzyme / goodwin / sir / enzyme-多起点）串行 vs 4 工作区并行，
   比较墙钟，并校验每个拟合的 R² 在两种模式下一致（容差 1e-6，多起点涉及随机初值）。

B. **崩溃恢复**：发起一个长调用，3 s 后杀掉 MATLAB 进程树，断言客户端抛
   ``BMA_SERVER_EXITED``；随后普通调用必须能惰性重启并成功——这是 bridge 语义的端到端验证。

    python scripts/pybma_bench_fit.py            # A
    python scripts/pybma_bench_fit.py --kill     # B
"""

from __future__ import annotations

import argparse
import json
import sys
import threading
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from pybma.client import MatlabClient  # noqa: E402
from pybma.errors import BmaError  # noqa: E402
from pybma.pool import MatlabPool  # noqa: E402
from pybma.protocol import kill_tree  # noqa: E402

SPEC = ROOT / "spec" / "examples"
DATA = SPEC / "data"

FITS = [
    ("enzyme", "enzyme_mm.json", "enzyme_progress.csv",
     {"P_obs": "P_obs", "S_obs": "S_obs"}, ["kf", "kr", "kcat"], 4),
    ("goodwin", "goodwin.json", "goodwin_timeseries.csv",
     {"m_obs": "m_obs", "p_obs": "p_obs"}, ["K", "h", "beta", "delta"], 3),
    ("sir", "sir.json", "sir_observations.csv",
     {"I_obs": "I_obs", "R_obs": "R_obs"}, ["beta", "gamma"], 3),
    ("enzyme_ms8", "enzyme_mm.json", "enzyme_progress.csv",
     {"P_obs": "P_obs", "S_obs": "S_obs"}, ["kf", "kr", "kcat"], 8),
]


def _call(name: str) -> dict:
    _, spec, data, omap, params, ms = next(f for f in FITS if f[0] == name)
    return {
        "spec_path": str((SPEC / spec).resolve()),
        "data_csv": str((DATA / data).resolve()),
        "output_map": omap,
        "options": {"params_to_fit": params, "multistart": ms},
    }


def _r2(payload: dict) -> float | None:
    res = payload.get("result") or {}
    metrics = res.get("metrics") or {}
    return metrics.get("r2")


def run_fit_bench(n_workers: int, timeout: float) -> int:
    pool = MatlabPool(ROOT / ".pybma-fit", n=n_workers, project_root=ROOT, call_timeout_s=timeout)
    try:
        t0 = time.monotonic()
        pool.warmup()
        boot_s = time.monotonic() - t0
        print(f"[boot] {n_workers} 台并行冷启动 {boot_s:.1f}s", flush=True)

        calls = [_call(name) for name, *_ in FITS]

        # 预热（只跑最短的 sir，避免把编译算进串行基线）
        pool.clients[0].call("fit.estimate", _call("sir"), timeout_s=timeout)
        print("[warm] 完成", flush=True)

        t0 = time.monotonic()
        serial = [pool.clients[0].call("fit.estimate", c, timeout_s=timeout) for c in calls]
        serial_s = time.monotonic() - t0
        print(f"[serial] {len(calls)} 个拟合 {serial_s:.1f}s", flush=True)

        t0 = time.monotonic()
        parallel = pool.map("fit.estimate", calls, timeout_s=timeout)
        parallel_s = time.monotonic() - t0
        print(f"[parallel] {len(calls)} 个拟合 {parallel_s:.1f}s  "
              f"(speedup {serial_s / parallel_s:.2f}x)", flush=True)

        rows, mism = [], []
        for (name, *_), a, b in zip(FITS, serial, parallel):
            ra, rb = _r2(a), _r2(b)
            same = ra is not None and rb is not None and abs(ra - rb) < 1e-6
            if not same:
                mism.append({"fit": name, "serial_r2": ra, "parallel_r2": rb})
            rows.append({"fit": name, "r2_serial": ra, "r2_parallel": rb,
                         "elapsed_ms": round(a.get("elapsed_ms") or 0)})

        out = {
            "ok": not mism,
            "n_workers": n_workers,
            "boot_s": round(boot_s, 2),
            "serial_s": round(serial_s, 2),
            "parallel_s": round(parallel_s, 2),
            "speedup": round(serial_s / parallel_s, 2),
            "fits": rows,
            "mismatches": mism,
        }
        print(json.dumps(out, ensure_ascii=False, indent=2))
        return 0 if out["ok"] else 1
    finally:
        pool.close(stop_servers=True)


def run_kill_test(timeout: float) -> int:
    work = ROOT / ".pybma-kill"
    client = MatlabClient(work, project_root=ROOT, call_timeout_s=timeout)
    client.ensure_server()
    pid = int((client.state() or {}).get("pid") or 0)
    print(f"[kill] server pid={pid}", flush=True)

    caught: dict = {}

    def _long_call() -> None:
        try:
            client.call("fit.estimate", _call("goodwin"), timeout_s=timeout)
            caught["result"] = "completed"
        except BmaError as exc:
            caught["error"] = exc.code
        except Exception as exc:  # noqa: BLE001
            caught["error"] = f"unexpected:{exc}"

    th = threading.Thread(target=_long_call, daemon=True)
    th.start()
    time.sleep(3.0)
    kill_tree(pid)
    th.join(timeout=90)
    print(f"[kill] 调用结果: {caught}", flush=True)

    # 惰性重启：下一次调用应自动拉起新服务器
    t0 = time.monotonic()
    try:
        out = client.call("run.list", {}, timeout_s=timeout)
        restarted = True
        detail = out.get("result")
    except BmaError as exc:
        restarted = False
        detail = exc.to_dict()
    boot_s = time.monotonic() - t0

    ok = caught.get("error") == "BMA_SERVER_EXITED" and restarted
    print(json.dumps({
        "ok": ok,
        "killed_call_error": caught.get("error"),
        "restart_ok": restarted,
        "restart_s": round(boot_s, 2),
        "detail": detail if not restarted else "run.list ok",
    }, ensure_ascii=False, indent=2))
    client.stop()
    return 0 if ok else 1


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--kill", action="store_true", help="跑崩溃恢复测试而不是拟合基准")
    ap.add_argument("--n", type=int, default=4)
    ap.add_argument("--timeout", type=float, default=900.0)
    args = ap.parse_args()
    return run_kill_test(args.timeout) if args.kill else run_fit_bench(args.n, args.timeout)


if __name__ == "__main__":
    raise SystemExit(main())
