"""run 目录索引：把 bma 产出的产物变成可查询的结构（SQLite + 摘要）。

存在的理由：``bma_*`` 工具每次查询都要过一次 MATLAB RPC（几十毫秒到几秒，还要冷启动）。
而"有哪些 run / 哪个模型 / 拟合指标多少 / 有没有报告"这类问题**根本不需要 MATLAB**——
扫文件就够。这一层让 ``pybma runs`` 在 **不启动 MATLAB** 的情况下 <100 ms 返回。

不复制科学结论：数值（R²、RMSE、参数值）从 ``fit.json`` / ``analysis.json`` 原样读取，
不重算、不推断；缺失就标缺失。
"""

from __future__ import annotations

import hashlib
import json
import os
import sqlite3
from dataclasses import dataclass, field
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable

SCHEMA_SQL = """
CREATE TABLE IF NOT EXISTS runs (
    run_id     TEXT PRIMARY KEY,
    work_dir   TEXT,
    run_dir    TEXT,
    created_at TEXT,
    agent_version TEXT,
    indexed_at TEXT
);
CREATE TABLE IF NOT EXISTS artifacts (
    run_id TEXT,
    path   TEXT,
    kind   TEXT,
    size   INTEGER,
    sha256 TEXT,
    mtime  REAL,
    PRIMARY KEY (run_id, path)
);
CREATE TABLE IF NOT EXISTS models (
    run_id  TEXT,
    name    TEXT,
    title   TEXT,
    kind    TEXT,
    n_states INTEGER,
    n_params INTEGER,
    spec_sha256 TEXT,
    PRIMARY KEY (run_id, name)
);
CREATE TABLE IF NOT EXISTS fits (
    run_id TEXT,
    fit_id TEXT,
    r2     REAL,
    rmse   REAL,
    n_params INTEGER,
    path   TEXT,
    PRIMARY KEY (run_id, fit_id)
);
"""

SKIP_DIRS = {"__pycache__", ".git"}


def _now() -> str:
    return datetime.now(timezone.utc).astimezone().isoformat(timespec="seconds")


def sha256_file(path: Path, chunk: int = 1 << 20) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        while True:
            block = fh.read(chunk)
            if not block:
                break
            h.update(block)
    return h.hexdigest()


def classify(rel: str) -> str:
    """按顶层目录分类产物。"""
    top = rel.split("/", 1)[0]
    return {
        "artifacts": "artifact",
        "data": "data",
        "figures": "figure",
        "fits": "fit",
        "models": "model",
        "literature": "literature",
        "report": "report",
        "report_src": "report_src",
        "logs": "log",
    }.get(top, "other")


@dataclass
class RunIndex:
    run_id: str
    run_dir: Path
    work_dir: str = ""
    created_at: str = ""
    agent_version: str = ""
    artifacts: list[dict] = field(default_factory=list)
    models: list[dict] = field(default_factory=list)
    fits: list[dict] = field(default_factory=list)
    sensitivities: list[dict] = field(default_factory=list)
    counts: dict = field(default_factory=dict)

    def to_dict(self) -> dict:
        return {
            "run_id": self.run_id,
            "run_dir": str(self.run_dir),
            "work_dir": self.work_dir,
            "created_at": self.created_at,
            "agent_version": self.agent_version,
            "counts": self.counts,
            "models": self.models,
            "fits": self.fits,
            "sensitivities": self.sensitivities,
            "artifacts": len(self.artifacts),
        }


def _read_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return None


def scan_run(run_dir: str | os.PathLike, hash_files: bool = True) -> RunIndex:
    """扫一个 run 目录。``hash_files=False`` 时跳过 SHA-256（大目录更快）。"""
    rd = Path(run_dir).resolve()
    meta = _read_json(rd / "run.json") or {}
    idx = RunIndex(
        run_id=str(meta.get("run_id") or rd.name),
        run_dir=rd,
        work_dir=str(meta.get("work_dir") or ""),
        created_at=str(meta.get("created_at") or ""),
        agent_version=str(meta.get("agent_version") or ""),
    )

    counts: dict[str, int] = {}
    for path in sorted(rd.rglob("*")):
        if not path.is_file():
            continue
        rel = path.relative_to(rd).as_posix()
        if any(part in SKIP_DIRS for part in rel.split("/")):
            continue
        kind = classify(rel)
        counts[kind] = counts.get(kind, 0) + 1
        stat = path.stat()
        idx.artifacts.append(
            {
                "path": rel,
                "kind": kind,
                "size": stat.st_size,
                "mtime": stat.st_mtime,
                "sha256": sha256_file(path) if hash_files else None,
            }
        )

    # 模型：spec.json 里的 name/title/kind + 状态数/参数数
    for spec_path in sorted((rd / "models").glob("*/spec.json")):
        spec = _read_json(spec_path)
        if not isinstance(spec, dict):
            continue
        idx.models.append(
            {
                "name": str(spec.get("name") or spec_path.parent.name),
                "title": str(spec.get("title") or ""),
                "kind": str(spec.get("kind") or ""),
                "n_states": len(spec.get("variables") or []),
                "n_params": len(spec.get("parameters") or []),
                "spec_sha256": sha256_file(spec_path) if hash_files else None,
            }
        )

    # 拟合：fit.json 的指标原样读取
    for fit_path in sorted((rd / "fits").glob("*/fit.json")):
        fit = _read_json(fit_path)
        if not isinstance(fit, dict):
            continue
        metrics = fit.get("metrics") or {}
        idx.fits.append(
            {
                "fit_id": str(fit.get("fit_id") or fit_path.parent.name),
                "r2": metrics.get("r2"),
                "rmse": metrics.get("rmse"),
                "n_params": len(fit.get("params") or fit.get("parameters") or []),
                "path": fit_path.relative_to(rd).as_posix(),
            }
        )

    # 敏感性/剖面：fits/<id>/sensitivity.csv（不是参数拟合，单独记）
    for sens in sorted((rd / "fits").glob("*/sensitivity.csv")):
        idx.sensitivities.append(
            {"dir": sens.parent.name, "path": sens.relative_to(rd).as_posix()}
        )

    idx.counts = dict(sorted(counts.items()))
    return idx

def write_sqlite(runs: Iterable[RunIndex], db_path: str | os.PathLike) -> dict:
    """把索引写入 SQLite（覆盖同 run_id 的行）。"""
    db = Path(db_path)
    db.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(db)
    try:
        conn.executescript(SCHEMA_SQL)
        n_runs = n_art = 0
        for idx in runs:
            conn.execute(
                "INSERT OR REPLACE INTO runs VALUES (?,?,?,?,?,?)",
                (
                    idx.run_id,
                    idx.work_dir,
                    str(idx.run_dir),
                    idx.created_at,
                    idx.agent_version,
                    _now(),
                ),
            )
            conn.execute("DELETE FROM artifacts WHERE run_id=?", (idx.run_id,))
            conn.executemany(
                "INSERT OR REPLACE INTO artifacts VALUES (?,?,?,?,?,?)",
                [
                    (idx.run_id, a["path"], a["kind"], a["size"], a["sha256"], a["mtime"])
                    for a in idx.artifacts
                ],
            )
            conn.execute("DELETE FROM models WHERE run_id=?", (idx.run_id,))
            conn.executemany(
                "INSERT OR REPLACE INTO models VALUES (?,?,?,?,?,?,?)",
                [
                    (
                        idx.run_id,
                        m["name"],
                        m["title"],
                        m["kind"],
                        m["n_states"],
                        m["n_params"],
                        m["spec_sha256"],
                    )
                    for m in idx.models
                ],
            )
            conn.execute("DELETE FROM fits WHERE run_id=?", (idx.run_id,))
            conn.executemany(
                "INSERT OR REPLACE INTO fits VALUES (?,?,?,?,?,?)",
                [
                    (idx.run_id, f["fit_id"], f["r2"], f["rmse"], f["n_params"], f["path"])
                    for f in idx.fits
                ],
            )
            n_runs += 1
            n_art += len(idx.artifacts)
        conn.commit()
        return {"db": str(db), "runs": n_runs, "artifacts": n_art}
    finally:
        conn.close()


def list_runs(work_dir: str | os.PathLike) -> list[dict]:
    """不启动 MATLAB：列出 ``<work_dir>/.bma/runs/*``。"""
    root = Path(work_dir).resolve() / ".bma" / "runs"
    if not root.is_dir():
        return []
    out = []
    for rd in sorted(root.iterdir(), key=lambda p: p.stat().st_mtime, reverse=True):
        if not rd.is_dir():
            continue
        meta = _read_json(rd / "run.json") or {}
        models = [p.parent.name for p in sorted((rd / "models").glob("*/spec.json"))]
        fits = [p.parent.name for p in sorted((rd / "fits").glob("*/fit.json"))]
        sens = [p.parent.name for p in sorted((rd / "fits").glob("*/sensitivity.csv"))]
        report = rd / "report" / "report.html"
        out.append(
            {
                "run_id": str(meta.get("run_id") or rd.name),
                "created_at": str(meta.get("created_at") or ""),
                "agent_version": str(meta.get("agent_version") or ""),
                "models": models,
                "fits": fits,
                "sensitivities": sens,
                "report": report.exists(),
                "size_mb": round(
                    sum(f.stat().st_size for f in rd.rglob("*") if f.is_file()) / 1e6, 2
                ),
            }
        )
    return out


def digest(idx: RunIndex, top: int = 12) -> dict:
    """一页式摘要：模型/拟合/图表/报告 + 最大的产物。"""
    figures = [a for a in idx.artifacts if a["kind"] == "figure"]
    reports = [a for a in idx.artifacts if a["kind"] == "report"]
    data = [a for a in idx.artifacts if a["kind"] == "data"]
    art = [a for a in idx.artifacts if a["kind"] == "artifact"]
    biggest = sorted(idx.artifacts, key=lambda a: a["size"], reverse=True)[:top]
    return {
        "run_id": idx.run_id,
        "created_at": idx.created_at,
        "agent_version": idx.agent_version,
        "counts": idx.counts,
        "models": idx.models,
        "fits": idx.fits,
        "sensitivities": idx.sensitivities,
        "report": [r["path"] for r in reports],
        "n_figures": len(figures),
        "n_data": len(data),
        "n_artifacts": len(art),
        "biggest": [
            {"path": a["path"], "size_mb": round(a["size"] / 1e6, 3)} for a in biggest
        ],
    }


__all__ = ["scan_run", "write_sqlite", "list_runs", "digest", "RunIndex", "sha256_file"]
