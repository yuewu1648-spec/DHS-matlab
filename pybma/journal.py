"""任务台账（JSONL）：让长批次可断点续跑。

一次扫描跑到一半、编排器被杀掉，不应该从头再来一遍（一次 goodwin 拟合就是 163 s）。
台账记录 ``(task_name, ok, ...)``；``--resume`` 时跳过已成功的同名任务。

设计：只追加、按 name 去重（后者覆盖前者），读的时候取每个 name 的最后一条。
"""

from __future__ import annotations

import json
import os
import threading
from datetime import datetime
from pathlib import Path


class Journal:
    def __init__(self, path: str | os.PathLike):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()

    def record(self, name: str, ok: bool, **fields) -> None:
        row = {
            "ts": datetime.now().astimezone().isoformat(timespec="seconds"),
            "name": name,
            "ok": bool(ok),
            **fields,
        }
        try:
            with self._lock:
                with open(self.path, "a", encoding="utf-8") as fh:
                    fh.write(json.dumps(row, ensure_ascii=False, default=str) + "\n")
        except OSError:
            pass

    def entries(self) -> list[dict]:
        if not self.path.is_file():
            return []
        rows = []
        for line in self.path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except ValueError:
                continue
        return rows

    def latest(self) -> dict[str, dict]:
        """name → 最后一条记录。"""
        out: dict[str, dict] = {}
        for row in self.entries():
            name = str(row.get("name") or "")
            if name:
                out[name] = row
        return out

    def completed(self) -> set[str]:
        """最近一次记录为 ok 的任务名。"""
        return {n for n, row in self.latest().items() if row.get("ok")}

    def pending(self, names: list[str]) -> list[str]:
        done = self.completed()
        return [n for n in names if n not in done]


__all__ = ["Journal"]
