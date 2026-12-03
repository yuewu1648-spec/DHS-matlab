"""任务遥测：每任务一行 JSONL，便于事后统计队列/重试/超时。

格式（一行一个事件）::

    {"ts":"2026-12-03T17:42:49+08:00","event":"call.ok","method":"model.simulate",
     "work_dir":"...","rpc_id":"r-...","elapsed_ms":6246,"wall_ms":6510}

设计原则：**只追加、不阻塞、失败静默**——遥测不能影响主流程。
"""

from __future__ import annotations

import json
import os
import threading
from datetime import datetime
from pathlib import Path
from typing import Any


class EventLog:
    def __init__(self, path: str | os.PathLike):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()

    def emit(self, event: str, **fields: Any) -> None:
        record = {
            "ts": datetime.now().astimezone().isoformat(timespec="milliseconds"),
            "event": event,
            **fields,
        }
        line = json.dumps(record, ensure_ascii=False, default=str)
        try:
            with self._lock:
                with open(self.path, "a", encoding="utf-8") as fh:
                    fh.write(line + "\n")
        except OSError:
            pass  # 遥测失败绝不影响主流程

    def read(self) -> list[dict]:
        if not self.path.is_file():
            return []
        out = []
        for line in self.path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                out.append(json.loads(line))
            except ValueError:
                continue
        return out

    def stats(self) -> dict:
        events = self.read()
        ok = sum(1 for e in events if e.get("event") == "call.ok")
        err = sum(1 for e in events if e.get("event") == "call.error")
        elapsed = [float(e.get("elapsed_ms") or 0) for e in events if e.get("event") == "call.ok"]
        elapsed.sort()
        return {
            "events": len(events),
            "ok": ok,
            "error": err,
            "elapsed_ms_p50": elapsed[len(elapsed) // 2] if elapsed else 0.0,
            "elapsed_ms_max": elapsed[-1] if elapsed else 0.0,
        }


__all__ = ["EventLog"]
