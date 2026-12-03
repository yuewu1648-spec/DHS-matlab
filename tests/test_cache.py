"""内容寻址缓存测试（不需要 MATLAB）。"""

from __future__ import annotations

import sys
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from pybma.cache import TaskCache, extract_outputs, materialize, task_fingerprint  # noqa: E402
from pybma.dag import fingerprints, run_dag  # noqa: E402
from pybma.tasks import Task, TaskResult  # noqa: E402


class CountingPool:
    def __init__(self):
        self.calls: list[str] = []
        self._exec = ThreadPoolExecutor(max_workers=4)
        self.lock = threading.Lock()

    def submit_task(self, task: Task):
        def run() -> TaskResult:
            with self.lock:
                self.calls.append(task.label())
            return TaskResult(ok=True, task=task, state="OK", elapsed_ms=12.0)

        return self._exec.submit(run)

    def close(self) -> None:
        self._exec.shutdown(wait=True)

    def __len__(self) -> int:  # run_dag 用 len(pool) 决定并发度
        return 2


class TestFingerprint(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = ROOT / ".tmp-tests" / f"fp-{id(self)}"
        self.tmp.mkdir(parents=True, exist_ok=True)

    def test_file_content_is_hashed_not_path(self) -> None:
        f = self.tmp / "spec.json"
        f.write_text('{"a": 1}', encoding="utf-8")
        m1 = materialize({"spec_path": str(f)})
        self.assertIn("$file", m1["spec_path"])

        f.write_text('{"a": 2}', encoding="utf-8")
        m2 = materialize({"spec_path": str(f)})
        self.assertNotEqual(m1["spec_path"]["$file"], m2["spec_path"]["$file"],
                            "改内容必须改指纹")

    def test_fingerprint_stable_and_sensitive(self) -> None:
        base = task_fingerprint("m", {"x": 1}, {"up": "abc"}, version="1.0")
        self.assertEqual(base, task_fingerprint("m", {"x": 1}, {"up": "abc"}, version="1.0"))
        self.assertNotEqual(base, task_fingerprint("m", {"x": 2}, {"up": "abc"}, version="1.0"))
        self.assertNotEqual(base, task_fingerprint("m", {"x": 1}, {"up": "zzz"}, version="1.0"))
        self.assertNotEqual(base, task_fingerprint("m", {"x": 1}, {"up": "abc"}, version="1.1"))


class TestCacheStore(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = ROOT / ".tmp-tests" / f"cache-{id(self)}"
        self.tmp.mkdir(parents=True, exist_ok=True)
        self.cache = TaskCache(self.tmp)

    def test_put_get_and_verify_outputs(self) -> None:
        out = self.tmp / "figure.png"
        out.write_bytes(b"\x89PNGdata")
        fp = "f" * 64
        self.cache.put(fp, {"method": "m", "name": "t", "elapsed_ms": 100,
                            "outputs": extract_outputs({"figures": [str(out)]})})
        for f in self.cache.root.glob("*.json"):
            f.write_text(f.read_text(encoding="utf-8").replace(str(out), str(out)), encoding="utf-8")
        self.assertIsNotNone(self.cache.get(fp), "产物存在时应命中")

        out.write_bytes(b"changed")  # 产物被改 → 不得复用
        self.assertIsNone(self.cache.get(fp), "产物变化必须视为未命中")

        out.unlink()  # 产物被删 → 不得复用
        self.assertIsNone(self.cache.get(fp), "产物缺失必须视为未命中")

    def test_stats_and_clear(self) -> None:
        self.cache.put("a" * 64, {"method": "m", "elapsed_ms": 50, "outputs": []})
        self.cache.put("b" * 64, {"method": "m", "elapsed_ms": 150, "outputs": []})
        st = self.cache.stats()
        self.assertEqual(st["entries"], 2)
        self.assertEqual(st["by_method"], {"m": 2})
        self.assertEqual(self.cache.clear(), 2)
        self.assertEqual(self.cache.stats()["entries"], 0)


class TestDagReuse(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = ROOT / ".tmp-tests" / f"dagcache-{id(self)}"
        self.tmp.mkdir(parents=True, exist_ok=True)
        self.cache = TaskCache(self.tmp)
        self.tasks = [
            Task("m", name="a", params={"x": 1}),
            Task("m", name="b", params={"y": 2}, depends_on=["a"]),
        ]

    def test_second_run_is_fully_cached_and_makes_no_calls(self) -> None:
        pool1 = CountingPool()
        try:
            run_dag(pool1, self.tasks, cache=self.cache, reuse=False, base_dir=str(self.tmp))
        finally:
            pool1.close()
        self.assertEqual(sorted(pool1.calls), ["a", "b"])

        pool2 = CountingPool()
        try:
            res = run_dag(pool2, self.tasks, cache=self.cache, reuse=True, base_dir=str(self.tmp))
        finally:
            pool2.close()
        self.assertEqual(pool2.calls, [], "命中缓存时不得调用 MATLAB")
        self.assertTrue(all(r.state == "CACHED" for r in res))

    def test_upstream_change_invalidates_downstream(self) -> None:
        before = fingerprints(self.tasks, base_dir=str(self.tmp))
        self.tasks[0].params["x"] = 99  # 只改上游
        after = fingerprints(self.tasks, base_dir=str(self.tmp))
        self.assertNotEqual(before["a"], after["a"])
        self.assertNotEqual(before["b"], after["b"], "上游变了，下游指纹必须跟着变（脏传播）")

    def test_unrelated_change_does_not_invalidate(self) -> None:
        before = fingerprints(self.tasks, base_dir=str(self.tmp))
        self.tasks[1].params["y"] = 3  # 只改下游自己
        after = fingerprints(self.tasks, base_dir=str(self.tmp))
        self.assertEqual(before["a"], after["a"], "下游变化不应影响上游指纹")
        self.assertNotEqual(before["b"], after["b"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
