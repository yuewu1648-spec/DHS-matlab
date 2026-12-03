"""重负载回归：用 pybma 跑真实建模调用（run.init → simulate → fit）。

目的不是"验证结果对不对"（那是 bma 自己的测试），而是验证**编排层在真实负载下不退化**：
冷启动、长调用、产物落盘、超时预算、优雅停止。

    python scripts/pybma_regress.py [--work .pybma-regress] [--multistart 4]
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from pybma.client import MatlabClient  # noqa: E402


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--work", default=str(ROOT / ".pybma-regress"))
    ap.add_argument("--multistart", type=int, default=4)
    ap.add_argument("--keep", action="store_true", help="结束时不停服务器")
    args = ap.parse_args()

    client = MatlabClient(
        args.work,
        project_root=ROOT,
        startup_timeout_s=300.0,
        call_timeout_s=900.0,
    )
    rows: list[dict] = []

    t_boot = time.monotonic()
    client.ensure_server()
    boot_s = time.monotonic() - t_boot

    def step(name: str, method: str, params: dict, run_dir: str | None = None) -> dict:
        t0 = time.monotonic()
        try:
            out = client.call(method, params, timeout_s=900.0, run_dir=run_dir)
            ok, err = True, None
            result = out["result"]
        except Exception as exc:  # noqa: BLE001 - 汇总里保留失败样本
            ok, err, result = False, str(exc), None
        wall = (time.monotonic() - t0) * 1000.0
        rows.append({"step": name, "method": method, "ok": ok, "wall_ms": wall, "error": err})
        print(f"[{'OK ' if ok else 'ERR'}] {name:<10} {method:<20} {wall / 1000:7.2f}s"
              + (f"  {err}" if err else ""))
        return {"ok": ok, "result": result, "error": err}

    run = step("run.init", "run.init", {"name": "pybma-regress"})
    run_dir = None
    if run["ok"] and isinstance(run["result"], dict):
        run_dir = run["result"].get("run_dir") or run["result"].get("run_dir_abs")
        print(f"       run_dir = {run_dir}")

    spec = "spec/examples/enzyme_mm.json"
    data = "spec/examples/data/enzyme_progress.csv"

    sim = step("simulate", "model.simulate", {"spec_path": spec}, run_dir=run_dir)
    if sim["ok"]:
        res = sim["result"] or {}
        print(f"       solver={res.get('solver')} success={res.get('success')}")

    fit = step(
        "fit",
        "fit.estimate",
        {
            "spec_path": spec,
            "data_csv": data,
            "output_map": {"P_obs": "P_obs", "S_obs": "S_obs"},
            "options": {
                "params_to_fit": ["kf", "kr", "kcat"],
                "multistart": int(args.multistart),
            },
        },
        run_dir=run_dir,
    )
    if fit["ok"]:
        res = fit["result"] or {}
        metrics = res.get("metrics") or {}
        print(f"       R2={metrics.get('r2')} RMSE={metrics.get('rmse')} "
              f"fit_id={res.get('fit_id')}")

    if not args.keep:
        stop = client.stop()
        print(f"[stop] graceful={stop['graceful']} pid={stop['pid']}")

    summary = {
        "ok": all(r["ok"] for r in rows),
        "boot_s": round(boot_s, 2),
        "work_dir": str(Path(args.work).resolve()),
        "run_dir": run_dir,
        "steps": [{**r, "wall_ms": round(r["wall_ms"], 1)} for r in rows],
    }
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    return 0 if summary["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
