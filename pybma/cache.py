"""内容寻址缓存（L4）：输入不变就不调用 MATLAB。

指纹定义（``pybma.fp.v1``）::

    sha256( method, 物化后的 params, agent_version, 排序后的上游(名,指纹) )

``params`` 里的**文件路径按内容哈希**，不是按路径字符串——所以改 `spec.json` 或数据 CSV 的内容
会让指纹变；把上游指纹并进哈希，使**脏传播自动级联**（改叶子参数 → 下游指纹全变），
不需要单独维护"哪些下游脏了"。

命中必须**验证产物**：条目里记录的每个输出文件仍在且 SHA-256 一致，否则按未命中处理。
宁可重算，也不返回陈旧结果。
"""

from __future__ import annotations

import hashlib
import json
import os
from datetime import datetime
from pathlib import Path
from typing import Any

FP_SCHEMA = "pybma.fp.v1"
CACHE_DIRNAME = ".pybma-cache"

#: 结果里被认为是"产物路径"的键名（其余字符串不追）
_OUTPUT_KEYS = {
    "timeseries_path", "path", "file", "spec_path", "report_path", "html_path",
    "markdown_path", "model_card_path", "fit_path", "csv", "png", "sbproj",
}


def _sha256_file(path: Path, chunk: int = 1 << 20) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as fh:
        while True:
            block = fh.read(chunk)
            if not block:
                break
            h.update(block)
    return h.hexdigest()


def _sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def agent_version(repo_root: Path | None = None) -> str:
    root = repo_root or Path(__file__).resolve().parents[1]
    try:
        return (root / "VERSION").read_text(encoding="utf-8").strip()
    except OSError:
        return "unknown"


def materialize(value: Any, base_dir: Path | None = None, depth: int = 0) -> Any:
    """把 params 里的文件路径替换成内容哈希，其余原样（保证可 JSON 序列化）。"""
    if depth > 8:
        return "<too-deep>"
    if isinstance(value, dict):
        return {k: materialize(v, base_dir, depth + 1) for k, v in sorted(value.items())}
    if isinstance(value, (list, tuple)):
        return [materialize(v, base_dir, depth + 1) for v in value]
    if isinstance(value, str):
        p = Path(value)
        if not p.is_absolute() and base_dir is not None:
            p = Path(base_dir) / value
        try:
            if p.is_file():
                return {"$file": _sha256_file(p), "name": Path(value).name}
        except OSError:
            pass
        return value
    if isinstance(value, (int, float, bool)) or value is None:
        return value
    return str(value)


def task_fingerprint(
    method: str,
    params: dict,
    upstream: dict[str, str] | None = None,
    version: str | None = None,
    base_dir: str | os.PathLike | None = None,
) -> str:
    payload = {
        "schema": FP_SCHEMA,
        "method": method,
        "params": materialize(params or {}, Path(base_dir) if base_dir else None),
        "agent_version": version or agent_version(),
        "upstream": sorted((upstream or {}).items()),
    }
    blob = json.dumps(payload, sort_keys=True, ensure_ascii=False, default=str)
    return _sha256_bytes(blob.encode("utf-8"))


def extract_outputs(result: Any, work_dir: str | os.PathLike | None = None) -> list[dict]:
    """从 RPC 结果里挑出真实存在的产物文件（含 SHA-256），用于命中验证。"""
    found: dict[str, str] = {}

    def visit(node: Any, key: str | None = None) -> None:
        if isinstance(node, dict):
            for k, v in node.items():
                visit(v, k)
        elif isinstance(node, (list, tuple)):
            for v in node:
                visit(v, key)
        elif isinstance(node, str) and len(node) < 4096:
            p = Path(node)
            if not p.is_absolute() and work_dir is not None:
                p = Path(work_dir) / node
            try:
                if p.is_file():
                    found[str(p)] = _sha256_file(p)
            except OSError:
                return

    visit(result)
    return [{"path": k, "sha256": v} for k, v in sorted(found.items())]


class TaskCache:
    """扁平目录缓存：``<root>/.pybma-cache/<fingerprint>.json``。"""

    def __init__(self, root: str | os.PathLike):
        self.root = Path(root).expanduser().resolve() / CACHE_DIRNAME
        self.root.mkdir(parents=True, exist_ok=True)

    def _entry_path(self, fp: str) -> Path:
        return self.root / f"{fp}.json"

    def get(self, fp: str, verify: bool = True) -> dict | None:
        path = self._entry_path(fp)
        try:
            entry = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return None
        if verify and not self.verify(entry):
            return None
        return entry

    @staticmethod
    def verify(entry: dict) -> bool:
        for out in entry.get("outputs") or []:
            p = Path(out.get("path") or "")
            try:
                if not p.is_file() or _sha256_file(p) != out.get("sha256"):
                    return False
            except OSError:
                return False
        return True

    def put(self, fp: str, entry: dict) -> dict:
        entry = {
            "fingerprint": fp,
            "created_at": datetime.now().astimezone().isoformat(timespec="seconds"),
            **entry,
        }
        self._entry_path(fp).write_text(
            json.dumps(entry, ensure_ascii=False, indent=2), encoding="utf-8"
        )
        return entry

    def stats(self) -> dict:
        entries = list(self.root.glob("*.json"))
        by_method: dict[str, int] = {}
        total_ms = 0.0
        for p in entries:
            try:
                e = json.loads(p.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                continue
            by_method[e.get("method", "?")] = by_method.get(e.get("method", "?"), 0) + 1
            total_ms += float(e.get("elapsed_ms") or 0.0)
        return {
            "cache_dir": str(self.root),
            "entries": len(entries),
            "by_method": by_method,
            "saved_ms_if_all_hit": round(total_ms, 1),
        }

    def clear(self) -> int:
        n = 0
        for p in self.root.glob("*.json"):
            try:
                p.unlink()
                n += 1
            except OSError:
                pass
        return n


__all__ = [
    "FP_SCHEMA",
    "CACHE_DIRNAME",
    "materialize",
    "task_fingerprint",
    "extract_outputs",
    "TaskCache",
    "agent_version",
]
