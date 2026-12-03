"""运行摘要（digest）：把一次批次的执行证据变成 JSON + Markdown 片段。

目的：让编排层的证据能直接进入交付物。``bma_report_build`` 的 ``extra_sections_json``
接受 Markdown 文件路径，所以这里的 ``to_markdown`` 输出可以原样当报告附录——
不用再起 MATLAB 去扫目录。

只搬运已有事实（任务耗时、状态、错误码、run 目录清单），不做推断、不美化失败。
"""

from __future__ import annotations

import json
from datetime import datetime
from pathlib import Path
from typing import Any, Iterable

SCHEMA = "pybma.digest.v1"


def _now() -> str:
    return datetime.now().astimezone().isoformat(timespec="seconds")


def _count(rows: list[dict], key: str) -> dict:
    out: dict[str, int] = {}
    for r in rows:
        k = str(r.get(key) or "?")
        out[k] = out.get(k, 0) + 1
    return out


def _assemble(rows: list[dict], work_dir, n_workers, extra: dict | None) -> dict:
    ok = [r for r in rows if r["ok"]]
    elapsed = sorted(r["elapsed_ms"] for r in ok)
    slowest = sorted(ok, key=lambda r: r["elapsed_ms"], reverse=True)[:3]
    digest = {
        "schema": SCHEMA,
        "generated_at": _now(),
        "work_dir": str(work_dir) if work_dir else None,
        "n_workers": n_workers,
        "n_tasks": len(rows),
        "n_ok": len(ok),
        "n_failed": len(rows) - len(ok),
        "by_state": _count(rows, "state"),
        "elapsed_ms": {
            "total": round(sum(elapsed), 1),
            "p50": elapsed[len(elapsed) // 2] if elapsed else 0.0,
            "max": elapsed[-1] if elapsed else 0.0,
        },
        "slowest": slowest,
        "failures": [r for r in rows if not r["ok"]],
        "tasks": rows,
    }
    if extra:
        digest.update(extra)
    return digest


def build_digest(
    results: Iterable[Any],
    work_dir: str | None = None,
    n_workers: int | None = None,
    extra: dict | None = None,
) -> dict:
    """从 ``TaskResult`` 列表构建摘要。"""
    rows = []
    for r in results:
        rows.append(
            {
                "name": r.task.label(),
                "method": r.task.method,
                "ok": bool(r.ok),
                "state": r.state,
                "elapsed_ms": round(float(r.elapsed_ms or 0), 1),
                "wall_ms": round(float(r.wall_ms or 0), 1),
                "attempts": int(r.attempts or 0),
                "error": (r.error or {}).get("code") if not r.ok else None,
                "error_message": (r.error or {}).get("message") if not r.ok else None,
            }
        )
    return _assemble(rows, work_dir, n_workers, extra)


def from_journal(journal_path: str | Path) -> list[dict]:
    """把台账行转成 digest 的 tasks 形状（用于事后重生成摘要）。"""
    rows = []
    path = Path(journal_path)
    if not path.is_file():
        return rows
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            rec = json.loads(line)
        except ValueError:
            continue
        rows.append(
            {
                "name": rec.get("name"),
                "method": rec.get("method"),
                "ok": bool(rec.get("ok")),
                "state": rec.get("state") or ("OK" if rec.get("ok") else "FAILED"),
                "elapsed_ms": float(rec.get("elapsed_ms") or 0.0),
                "wall_ms": float(rec.get("elapsed_ms") or 0.0),
                "attempts": int(rec.get("attempts") or 1),
                "error": None if rec.get("ok") else "JOURNAL_FAILED",
                "error_message": None,
            }
        )
    return rows


def build_digest_from_journal(journal_path: str | Path, work_dir: str | None = None) -> dict:
    """事后从台账重建摘要（不需要 MATLAB）。"""
    return _assemble(from_journal(journal_path), work_dir, None, None)


def to_markdown(digest: dict, runs: list[dict] | None = None) -> str:
    """渲染成 ``bma_report_build`` 能直接吃的附录 Markdown。"""
    lines = ["## 编排与运行证据（pybma）", ""]
    conc = digest.get("n_workers")
    conc_txt = f"{conc} 个工作区" if conc else "并发度未记录"
    lines.append(
        f"- 任务 {digest['n_tasks']} 个：成功 {digest['n_ok']}，失败 {digest['n_failed']}；{conc_txt}。"
    )
    e = digest.get("elapsed_ms") or {}
    if e.get("total"):
        lines.append(
            f"- 单次调用耗时（成功任务）：p50 {e.get('p50', 0) / 1000:.2f} s，"
            f"最长 {e.get('max', 0) / 1000:.2f} s，合计 {e.get('total', 0) / 1000:.2f} s。"
        )
    slow = digest.get("slowest") or []
    if slow:
        lines.append(
            "- 最慢的三个：" + "，".join(f"`{r['name']}` {r['elapsed_ms'] / 1000:.2f} s" for r in slow)
        )
    lines.append("")

    lines.append("| 任务 | 方法 | 状态 | 耗时 (s) | 尝试 |")
    lines.append("|---|---|---|---|---|")
    for r in digest.get("tasks") or []:
        lines.append(
            f"| {r['name']} | `{r['method']}` | {r['state']} | "
            f"{r['elapsed_ms'] / 1000:.2f} | {r['attempts']} |"
        )

    failures = digest.get("failures") or []
    if failures:
        lines += ["", "### 失败任务（未隐藏）", ""]
        for r in failures:
            lines.append(
                f"- `{r['name']}`（{r['method']}）：{r['error']} — {r.get('error_message') or '—'}"
            )

    if runs:
        lines += ["", "### 工作区内的 run", "", "| run | 模型 | 拟合 | 报告 | 体积 (MB) |", "|---|---|---|---|---|"]
        for run in runs:
            lines.append(
                f"| {run['run_id']} | {', '.join(run.get('models') or []) or '—'} | "
                f"{len(run.get('fits') or [])} | {'是' if run.get('report') else '否'} | {run.get('size_mb')} |"
            )
    lines.append("")
    return "\n".join(lines)


def write_digest(digest: dict, markdown: str, out_path: str | Path) -> dict:
    """写 JSON，并在同目录写同名 ``.md``。"""
    out = Path(out_path)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(digest, ensure_ascii=False, indent=2), encoding="utf-8")
    md = out.with_suffix(".md")
    md.write_text(markdown, encoding="utf-8")
    return {"json": str(out), "markdown": str(md)}


__all__ = [
    "build_digest",
    "build_digest_from_journal",
    "from_journal",
    "to_markdown",
    "write_digest",
    "SCHEMA",
]
