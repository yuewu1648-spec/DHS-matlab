"""系统资源探测：给"开几个 MATLAB worker"一个数据支撑的默认值。

每个 MATLAB 常驻约 1.5–3 GB、冷启动 15–120 s，所以池子大小不是越大越好：
16 GB 机器开 8 个会直接换页，反而比串行慢。
"""

from __future__ import annotations

import os
import sys

DEFAULT_RESERVE_GB = 4.0
DEFAULT_PER_WORKER_GB = 3.0
DEFAULT_CAP = 8


def memory_gb() -> dict:
    """返回 ``{"total_gb":..., "available_gb":...}``；取不到时给 None。"""
    try:
        if os.name == "nt":
            import ctypes
            from ctypes import wintypes

            class MEMORYSTATUSEX(ctypes.Structure):
                _fields_ = [
                    ("dwLength", wintypes.DWORD),
                    ("dwMemoryLoad", wintypes.DWORD),
                    ("ullTotalPhys", ctypes.c_ulonglong),
                    ("ullAvailPhys", ctypes.c_ulonglong),
                    ("ullTotalPageFile", ctypes.c_ulonglong),
                    ("ullAvailPageFile", ctypes.c_ulonglong),
                    ("ullTotalVirtual", ctypes.c_ulonglong),
                    ("ullAvailVirtual", ctypes.c_ulonglong),
                    ("ullAvailExtendedVirtual", ctypes.c_ulonglong),
                ]

            stat = MEMORYSTATUSEX()
            stat.dwLength = ctypes.sizeof(MEMORYSTATUSEX)
            if not ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(stat)):
                return {"total_gb": None, "available_gb": None}
            gb = 1024.0 ** 3
            return {
                "total_gb": round(stat.ullTotalPhys / gb, 1),
                "available_gb": round(stat.ullAvailPhys / gb, 1),
            }
        # POSIX
        page = os.sysconf("SC_PAGE_SIZE")
        total = os.sysconf("SC_PHYS_PAGES") * page
        avail = os.sysconf("SC_AVPHYS_PAGES") * page
        gb = 1024.0 ** 3
        return {"total_gb": round(total / gb, 1), "available_gb": round(avail / gb, 1)}
    except (AttributeError, OSError, ValueError):  # pragma: no cover
        return {"total_gb": None, "available_gb": None}


def recommend_workers(
    reserve_gb: float = DEFAULT_RESERVE_GB,
    per_worker_gb: float = DEFAULT_PER_WORKER_GB,
    cap: int = DEFAULT_CAP,
    available_gb: float | None = None,
) -> dict:
    """``n = clamp(floor((可用 − 预留) / 单worker), 1, cap)``。"""
    mem = memory_gb()
    avail = float(available_gb if available_gb is not None else (mem["available_gb"] or 0.0))
    raw = int((avail - reserve_gb) // per_worker_gb)
    n = max(1, min(cap, raw))
    return {
        "recommended_workers": n,
        "available_gb": round(avail, 1),
        "reserve_gb": reserve_gb,
        "per_worker_gb": per_worker_gb,
        "cap": cap,
        "total_gb": mem["total_gb"],
        "rationale": (
            f"({avail:.1f} GB 可用 − {reserve_gb:.1f} GB 预留) / {per_worker_gb:.1f} GB"
            f" = {raw}，限制在 [1, {cap}] → {n}"
        ),
        "note": "每个 MATLAB 常驻约 1.5–3 GB；超过建议值会开始换页，反而变慢。",
    }


__all__ = ["memory_gb", "recommend_workers"]
