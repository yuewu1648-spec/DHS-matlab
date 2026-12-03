"""命令行入口：``python -m pybma <command>``。

    pybma doctor  --work-dir W            启动并体检一台服务器
    pybma call    METHOD --params '{".."}' 直接发一次 RPC
    pybma bench   --work-root R --n 2      串行 vs 并行吞吐对比
    pybma health  --work-dir W             只读状态
    pybma stop    --work-dir W             优雅停止
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

from . import __version__
from .artifacts import digest, list_runs, scan_run, write_sqlite
from .client import MatlabClient
from .errors import BmaError
from .journal import Journal
from .pool import MatlabPool
from .protocol import kill_tree, pid_alive, read_json
from .report import build_digest, build_digest_from_journal, to_markdown, write_digest
from .schedule import CostModel, lpt_order, params_key, plan_batch
from .sysinfo import recommend_workers
from .tasks import Task, run_task, summarize
from .telemetry import EventLog


def _setup_stdout() -> None:
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")  # type: ignore[attr-defined]
        except (AttributeError, ValueError):
            pass


def _dump(obj, pretty: bool = True) -> None:
    print(json.dumps(obj, ensure_ascii=False, indent=2 if pretty else None, default=str))


def _client(args) -> MatlabClient:
    return MatlabClient(
        args.work_dir,
        project_root=args.project_root,
        server_subdir=args.server_subdir,
        startup_timeout_s=args.startup_timeout,
        call_timeout_s=args.timeout,
        verbose=args.verbose,
    )


# --------------------------------------------------------------------------
def cmd_doctor(args) -> int:
    client = _client(args)
    t0 = time.monotonic()
    boot_s = None
    if not client.is_running():
        if args.no_spawn:
            _dump({"ok": False, "error": "server absent (--no-spawn)", "health": client.health()})
            return 2
        client.ensure_server()
        boot_s = time.monotonic() - t0
    else:
        boot_s = 0.0

    ping = client.call("server.ping", {}, timeout_s=60)
    info = {}
    try:
        info = client.call("server.info", {}, timeout_s=60)["result"] or {}
    except BmaError as exc:  # info 不可用不影响体检结论
        info = {"error": exc.to_dict()}

    _dump(
        {
            "ok": True,
            "boot_s": round(boot_s, 2) if boot_s is not None else None,
            "ping": ping["result"],
            "info": info,
            "health": client.health(),
        }
    )
    return 0


def cmd_call(args) -> int:
    params = {}
    if args.params_file:
        params = json.loads(Path(args.params_file).read_text(encoding="utf-8-sig"))
    elif args.params:
        params = json.loads(args.params)
    client = _client(args)
    payload = client.call(args.method, params, timeout_s=args.timeout, run_dir=args.run_dir)
    _dump({"ok": True, "method": args.method, **payload})
    return 0


def cmd_health(args) -> int:
    client = _client(args)
    st = client.health()
    _dump({"ok": bool(st["running"]), "health": st})
    return 0 if st["running"] else 2


def cmd_stop(args) -> int:
    client = _client(args)
    _dump({"ok": True, **client.stop()})
    return 0


def cmd_bench(args) -> int:
    """先串行再并行，同一批调用，比较墙钟。"""
    calls = int(args.calls)
    n = int(args.n)
    root = Path(args.work_root).resolve()
    params = {}
    if getattr(args, "params_file", ""):
        params = json.loads(Path(args.params_file).read_text(encoding="utf-8-sig"))
    elif args.params:
        params = json.loads(args.params)

    pool = MatlabPool(
        root,
        n=n,
        project_root=args.project_root,
        startup_timeout_s=args.startup_timeout,
        call_timeout_s=args.timeout,
    )
    try:
        t_boot = time.monotonic()
        pool.warmup()
        boot_s = time.monotonic() - t_boot

        # 串行基线：只用第 1 台服务器跑 n*calls 次
        serial_client = pool.clients[0]
        t0 = time.monotonic()
        for _ in range(n * calls):
            serial_client.call(args.method, params, timeout_s=args.timeout)
        serial_s = time.monotonic() - t0

        # 并行：n 台并行，各 calls 次
        t0 = time.monotonic()
        pool.map(args.method, [params for _ in range(n * calls)], timeout_s=args.timeout)
        parallel_s = time.monotonic() - t0

        _dump(
            {
                "ok": True,
                "method": args.method,
                "workers": n,
                "calls": n * calls,
                "boot_s": round(boot_s, 2),
                "serial_s": round(serial_s, 3),
                "parallel_s": round(parallel_s, 3),
                "speedup": round(serial_s / parallel_s, 2) if parallel_s > 0 else None,
                "calls_per_s_serial": round(n * calls / serial_s, 1) if serial_s else None,
                "calls_per_s_parallel": round(n * calls / parallel_s, 1) if parallel_s else None,
            }
        )
        return 0
    finally:
        pool.close(stop_servers=args.stop_after)


def _load_tasks(path: str, default_timeout: float | None = None) -> list[Task]:
    raw = json.loads(Path(path).read_text(encoding="utf-8-sig"))
    return [
        Task(
            method=t["method"],
            params=t.get("params") or {},
            name=t.get("name", f"{t['method']}#{i}"),
            timeout_s=t.get("timeout_s") or default_timeout,
            depends_on=list(t.get("depends_on") or []),
        )
        for i, t in enumerate(raw)
    ]


def _stratified_sample(tasks: list[Task], per_method: int = 1) -> list[Task]:
    """每个方法抽前 per_method 个（保持原顺序），用于冷启动校准。"""
    seen: dict[str, int] = {}
    out: list[Task] = []
    for t in tasks:
        if seen.get(t.method, 0) < per_method:
            out.append(t)
            seen[t.method] = seen.get(t.method, 0) + 1
    return out

def _record(journal: Journal, res) -> None:
    journal.record(
        res.task.label(),
        res.ok,
        method=res.task.method,
        params_key=params_key(res.task.params),
        state=res.state,
        elapsed_ms=round(res.elapsed_ms, 1),
        attempts=res.attempts,
    )


def _execute(tasks: list[Task], n: int, args, journal: Journal) -> list:
    results = []
    if n > 1:
        pool = MatlabPool(
            Path(args.work_root).resolve(),
            n=n,
            project_root=args.project_root,
            startup_timeout_s=args.startup_timeout,
            call_timeout_s=args.timeout,
        )
        try:
            pool.warmup()
            futures = [pool.submit_task(t) for t in tasks]
            for fut in futures:
                res = fut.result()
                results.append(res)
                _record(journal, res)
        finally:
            pool.close(stop_servers=args.stop_after)
    else:
        client = _client(args)
        try:
            for t in tasks:
                res = run_task(client, t)
                results.append(res)
                _record(journal, res)
        finally:
            if args.stop_after:
                client.stop()
    return results


def _execute_dag(tasks: list[Task], n: int, args, journal: Journal) -> list:
    """按依赖执行（DAG）：上游失败则下游 SKIPPED；可选内容寻址复用。"""
    from .cache import TaskCache
    from .dag import precheck, run_dag
    from .tasks import TaskResult

    reuse = bool(getattr(args, "reuse", False))
    cache = None if getattr(args, "no_cache", False) else TaskCache(args.work_root)

    # 全部命中：连 MATLAB 都不启动
    if reuse and cache is not None:
        hits = precheck(tasks, cache, base_dir=str(args.work_dir or ""))
        if len(hits) == len(tasks):
            results = [
                TaskResult(ok=True, task=t, state="CACHED", elapsed_ms=0.0, wall_ms=0.0, attempts=0,
                           result={"cached": True})
                for t in tasks
            ]
            for r in results:
                _record(journal, r)
            print(f"[reuse] {len(tasks)}/{len(tasks)} 个任务命中缓存，未启动 MATLAB", file=sys.stderr)
            return results

    pool = MatlabPool(
        Path(args.work_root).resolve(),
        n=n,
        project_root=args.project_root,
        startup_timeout_s=args.startup_timeout,
        call_timeout_s=args.timeout,
    )
    try:
        pool.warmup()
        model = CostModel.from_jsonl([journal.path])
        return run_dag(
            pool,
            tasks,
            model=model,
            max_workers=n,
            on_result=lambda r: _record(journal, r),
            cache=cache,
            reuse=reuse,
            work_dir=str(args.work_dir or ""),
            base_dir=str(args.work_dir or ""),
        )
    finally:
        pool.close(stop_servers=args.stop_after)


def _auto_n(tasks: list[Task], journal_path: str, args) -> int:
    """有历史就用预测的 plateau 点；没有就按内存给默认值（并说明）。"""
    cap = int(getattr(args, "max_workers", 4))
    model = CostModel.from_jsonl([journal_path])
    if model.global_samples:
        info = plan_batch(tasks, model, n_max=cap)
        n = info["plateau_n"] or info["best_n"]
        n = max(1, min(cap, len(tasks), n))
        print(
            f"[auto-n] n={n}：历史 {len(model.global_samples)} 条，plateau={info['plateau_n']}，"
            f"预测完工 {info['best_lpt_makespan_s']}s",
            file=sys.stderr,
        )
    else:
        n = max(1, min(cap, len(tasks), recommend_workers()["recommended_workers"]))
        print(f"[auto-n] n={n}：无历史，按可用内存给默认值（先跑一批再看 plan）", file=sys.stderr)
    return n


def cmd_run(args) -> int:
    """跑一个任务清单（JSON 数组），可并行、可断点续跑、可自动选并发度。"""
    tasks = _load_tasks(args.tasks, args.timeout)
    journal_path = args.journal or str(Path(args.work_root) / ".pybma-journal.jsonl")
    journal = Journal(journal_path)
    if getattr(args, "adaptive", False) and len(tasks) > 1:
        model = CostModel.from_jsonl([journal_path])
        tasks = lpt_order(tasks, model)
        print(f"[adaptive] 按历史耗时降序派发（已知样本 {len(model.global_samples)}）", file=sys.stderr)
    if args.resume:
        names = [t.label() for t in tasks]
        keep = set(journal.pending(names))
        skipped = len(tasks) - len(keep)
        tasks = [t for t in tasks if t.label() in keep]
        print(f"[resume] 已完成 {skipped} 个，剩余 {len(tasks)} 个", file=sys.stderr)

    n = int(args.n)
    if getattr(args, "auto_n", False) and n <= 1 and len(tasks) > 1:
        n = _auto_n(tasks, journal_path, args)

    use_dag = bool(getattr(args, "dag", False)) or any(t.depends_on for t in tasks)
    if use_dag and len(tasks) > 1:
        results = _execute_dag(tasks, max(1, n), args, journal)
    else:
        results = _execute(tasks, n, args, journal)
    digest_paths = None
    if getattr(args, "digest", ""):
        runs = list_runs(args.work_root) if Path(args.work_root).exists() else []
        dg = build_digest(results, work_dir=args.work_dir, n_workers=n)
        digest_paths = write_digest(dg, to_markdown(dg, runs), args.digest)
    _dump(
        {
            "ok": all(r.ok for r in results),
            "n_workers": n,
            "summary": summarize(results),
            "digest": digest_paths,
            "results": [r.to_dict() for r in results],
        }
    )
    return 0 if all(r.ok for r in results) else 1


def cmd_report(args) -> int:
    """从台账重建 digest（JSON + 可直接喂给 bma_report_build 的 Markdown）。"""
    dg = build_digest_from_journal(args.journal, args.work_dir)
    runs = list_runs(args.work_dir) if args.work_dir else []
    out = args.out or str(Path(args.journal).with_suffix(".digest.json"))
    paths = write_digest(dg, to_markdown(dg, runs), out)
    _dump({"ok": True, **paths, "n_tasks": dg["n_tasks"], "n_failed": dg["n_failed"]})
    return 0


def cmd_calibrate(args) -> int:
    """冷启动校准：分层抽样跑一小批，把真实耗时写进台账，供后续 plan/auto-n 使用。

    没有历史时任何"静态特征先验"都不靠谱（见 docs/PY_ORCHESTRATION.md 的特征分析），
    所以这里用"先测再排"代替"猜"。
    """
    tasks = _load_tasks(args.tasks, args.timeout)
    sample = _stratified_sample(tasks, args.sample)
    if not sample:
        _dump({"ok": False, "error": "没有可抽样的任务"})
        return 2
    journal_path = args.journal or str(Path(args.work_root) / ".pybma-journal.jsonl")
    n = max(1, min(args.n, len(sample)))
    print(
        f"[calibrate] 抽样 {len(sample)}/{len(tasks)} 个（每个方法最多 {args.sample} 个），n={n}",
        file=sys.stderr,
    )
    results = _execute(sample, n, args, Journal(journal_path))
    _dump(
        {
            "ok": all(r.ok for r in results),
            "sampled": [r.to_dict() for r in results],
            "journal": journal_path,
            "next": f"pybma plan --tasks {args.tasks} --history {journal_path}",
        }
    )
    return 0 if all(r.ok for r in results) else 1

def cmd_plan(args) -> int:
    # 带任务清单：按历史耗时预测完工时间，比较 n=1..N 与 FIFO/LPT
    if getattr(args, "tasks", ""):
        raw = json.loads(Path(args.tasks).read_text(encoding="utf-8-sig"))
        tasks = [
            Task(
                method=t["method"],
                params=t.get("params") or {},
                name=t.get("name", f"{t['method']}#{i}"),
                timeout_s=t.get("timeout_s"),
            )
            for i, t in enumerate(raw)
        ]
        history = args.history or [str(Path(args.work_root) / ".pybma-journal.jsonl")]
        model = CostModel.from_jsonl(history)
        out = plan_batch(tasks, model, n_max=args.n_max)
        out.update({"ok": True, "cost_model": model.coverage(), "history": [str(h) for h in history]})
        _dump(out)
        return 0

    info = recommend_workers(
        reserve_gb=args.reserve,
        per_worker_gb=args.per_worker,
        cap=args.cap,
        available_gb=args.available,
    )
    _dump({"ok": True, **info})
    return 0


def cmd_cache(args) -> int:
    from .cache import TaskCache

    cache = TaskCache(args.work_root)
    if args.action == "clear":
        _dump({"ok": True, "cleared": cache.clear(), "cache_dir": str(cache.root)})
        return 0
    _dump({"ok": True, **cache.stats()})
    return 0


def cmd_reap(args) -> int:
    """回收 work_root 下所有残留服务器（按 state.json 里的 pid）。

    典型场景：编排器被杀、工作区被删，MATLAB 进程还在（每个占 1.5–3 GB）。
    """
    root = Path(args.work_root).resolve()
    rows = []
    for st_path in sorted(root.rglob(".bma/*/state.json")):
        st = read_json(st_path) or {}
        pid = int(st.get("pid") or 0)
        alive = bool(pid) and pid_alive(pid)
        did_kill = False
        if alive and not args.dry_run:
            did_kill = kill_tree(pid)
        rows.append(
            {
                "state": str(st_path),
                "pid": pid or None,
                "alive": alive,
                "killed": did_kill,
            }
        )
    _dump({"ok": True, "work_root": str(root), "found": len(rows), "servers": rows})
    return 0



# --------------------------------------------------------------------------
# 纯文件系统命令：不启动 MATLAB
# --------------------------------------------------------------------------
def cmd_runs(args) -> int:
    rows = list_runs(args.work_dir)
    _dump({"ok": True, "n": len(rows), "runs": rows})
    return 0


def cmd_digest(args) -> int:
    idx = scan_run(args.run_dir, hash_files=not args.no_hash)
    out = {"ok": True, "digest": digest(idx)}
    if args.db:
        out["db"] = write_sqlite([idx], args.db)
    _dump(out)
    return 0


def cmd_index(args) -> int:
    work = Path(args.work_dir).resolve()
    root = work / ".bma" / "runs"
    if not root.is_dir():
        _dump({"ok": False, "error": f"没有 run 目录：{root}"})
        return 2
    runs = [scan_run(p, hash_files=not args.no_hash) for p in sorted(root.iterdir()) if p.is_dir()]
    db = args.db or str(work / ".bma" / "index.sqlite")
    _dump({"ok": True, **write_sqlite(runs, db), "runs": [r.run_id for r in runs]})
    return 0


def cmd_stats(args) -> int:
    log = EventLog(args.events)
    _dump({"ok": True, "events_path": str(log.path), **log.stats()})
    return 0


# --------------------------------------------------------------------------
def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="pybma", description=f"pybma {__version__} — MATLAB 内核的 Python 编排层")
    p.add_argument("--version", action="version", version=__version__)

    def common(sp: argparse.ArgumentParser, work_arg: str = "--work-dir") -> None:
        sp.add_argument(work_arg, dest="work_dir", default=".", help="工作区（服务器绑定到它）")
        sp.add_argument("--project-root", default=None, help="agent 仓库根（含 matlab/+bma）")
        sp.add_argument("--server-subdir", default="server")
        sp.add_argument("--startup-timeout", type=float, default=300.0)
        sp.add_argument("--timeout", type=float, default=600.0)
        sp.add_argument("--verbose", action="store_true")

    sp = p.add_subparsers(dest="command", required=True)

    d = sp.add_parser("doctor", help="启动并体检")
    common(d)
    d.add_argument("--no-spawn", action="store_true", help="只检查，不启动")
    d.set_defaults(func=cmd_doctor)

    c = sp.add_parser("call", help="发一次 RPC")
    common(c)
    c.add_argument("method")
    c.add_argument("--params", default="")
    c.add_argument("--params-file", default="")
    c.add_argument("--run-dir", default=None)
    c.set_defaults(func=cmd_call)

    h = sp.add_parser("health", help="只读状态")
    common(h)
    h.set_defaults(func=cmd_health)

    s = sp.add_parser("stop", help="停止服务器")
    common(s)
    s.set_defaults(func=cmd_stop)

    b = sp.add_parser("bench", help="串行 vs 并行吞吐")
    b.add_argument("--work-root", default="./.pybma-bench")
    b.add_argument("--n", type=int, default=2)
    b.add_argument("--calls", type=int, default=4, help="每台服务器的调用数")
    b.add_argument("--method", default="server.ping")
    b.add_argument("--params", default="", help="JSON 参数（对每次调用相同）")
    b.add_argument("--params-file", default="", help="JSON 参数文件（Windows 下更稳）")
    b.add_argument("--project-root", default=None)
    b.add_argument("--startup-timeout", type=float, default=300.0)
    b.add_argument("--timeout", type=float, default=120.0)
    b.add_argument("--stop-after", action="store_true")
    b.set_defaults(func=cmd_bench)

    r = sp.add_parser("run", help="跑任务清单")
    common(r)
    r.add_argument("tasks", help="JSON 数组：[{method,params,name,timeout_s}]")
    r.add_argument("--n", type=int, default=1, help=">1 时用多工作区并行")
    r.add_argument("--work-root", default="./.pybma-run")
    r.add_argument("--stop-after", action="store_true")
    r.add_argument("--resume", action="store_true", help="跳过台账里已成功的任务（需 name 稳定）")
    r.add_argument("--adaptive", action="store_true", help="按历史耗时降序派发（LPT）")
    r.add_argument("--auto-n", action="store_true", help="按台账预测的 plateau 点自动选并发度")
    r.add_argument("--max-workers", type=int, default=4, help="--auto-n 的上限")
    r.add_argument("--digest", default="", help="写运行摘要 JSON + 同名 .md")
    r.add_argument("--dag", action="store_true", help="按 depends_on 做依赖调度（上游失败则下游跳过）")
    r.add_argument("--reuse", action="store_true", help="内容寻址复用：指纹命中且产物有效则不调用 MATLAB")
    r.add_argument("--no-cache", action="store_true", help="不读写缓存（默认会写入，便于下次复用）")
    r.add_argument("--journal", default="", help="台账路径（默认 <work-root>/.pybma-journal.jsonl）")
    r.set_defaults(func=cmd_run)

    cal = sp.add_parser("calibrate", help="冷启动校准：抽样跑一小批，填充耗时台账")
    common(cal)
    cal.add_argument("tasks", help="完整任务清单 JSON")
    cal.add_argument("--sample", type=int, default=1, help="每个方法抽几个")
    cal.add_argument("--n", type=int, default=2, help="抽样时的并发度")
    cal.add_argument("--work-root", default="./.pybma-run")
    cal.add_argument("--journal", default="")
    cal.add_argument("--stop-after", action="store_true")
    cal.set_defaults(func=cmd_calibrate)

    rep = sp.add_parser("report", help="从台账重建 digest（JSON + 报告附录 Markdown）")
    rep.add_argument("--journal", required=True)
    rep.add_argument("--work-dir", default="")
    rep.add_argument("--out", default="")
    rep.set_defaults(func=cmd_report)

    ch = sp.add_parser("cache", help="查看/清理内容寻址缓存")
    ch.add_argument("action", choices=["stats", "clear"])
    ch.add_argument("--work-root", required=True)
    ch.set_defaults(func=cmd_cache)

    pl = sp.add_parser("plan", help="按内存或按任务清单推荐并发度/派发顺序")
    pl.add_argument("--reserve", type=float, default=4.0, help="为系统预留的 GB")
    pl.add_argument("--per-worker", type=float, default=3.0, help="每个 MATLAB 约占用 GB")
    pl.add_argument("--cap", type=int, default=8)
    pl.add_argument("--available", type=float, default=None, help="覆盖可用内存（GB，测试用）")
    pl.add_argument("--tasks", default="", help="任务清单 JSON：预测 n 与 FIFO/LPT 完工时间")
    pl.add_argument("--history", action="append", default=None, help="历史台账 JSONL（可重复）")
    pl.add_argument("--n-max", type=int, default=8)
    pl.add_argument("--work-root", default="./.pybma-run", help="默认台账位置")
    pl.set_defaults(func=cmd_plan)

    rp = sp.add_parser("reap", help="回收 work_root 下残留的 MATLAB 服务器")
    rp.add_argument("--work-root", required=True)
    rp.add_argument("--dry-run", action="store_true")
    rp.set_defaults(func=cmd_reap)

    # --- 纯文件系统命令（不需要 MATLAB） ---
    rl = sp.add_parser("runs", help="列出 run（不启动 MATLAB）")
    rl.add_argument("--work-dir", default=".")
    rl.set_defaults(func=cmd_runs)

    dg = sp.add_parser("digest", help="一页式 run 摘要 + 可选写 SQLite")
    dg.add_argument("--run-dir", required=True)
    dg.add_argument("--db", default=None)
    dg.add_argument("--no-hash", action="store_true", help="跳过 SHA-256（大目录更快）")
    dg.set_defaults(func=cmd_digest)

    ix = sp.add_parser("index", help="索引 work_dir 下所有 run 到 SQLite")
    ix.add_argument("--work-dir", required=True)
    ix.add_argument("--db", default=None)
    ix.add_argument("--no-hash", action="store_true")
    ix.set_defaults(func=cmd_index)

    st = sp.add_parser("stats", help="读取 JSONL 遥测统计")
    st.add_argument("--events", required=True)
    st.set_defaults(func=cmd_stats)
    return p


def main(argv: list[str] | None = None) -> int:
    _setup_stdout()
    args = build_parser().parse_args(argv)
    try:
        return int(args.func(args))
    except BmaError as exc:
        _dump({"ok": False, "error": exc.to_dict()})
        return 1
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
