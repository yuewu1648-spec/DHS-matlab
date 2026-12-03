"""DAG 调度单元测试（不需要 MATLAB）。"""

from __future__ import annotations

import os
import sys
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from pybma.dag import DagError, run_dag, topo_order, validate  # noqa: E402
from pybma.tasks import Task, TaskResult  # noqa: E402


class FakePool:
    """submit_task 立即返回 Future；用 outcomes 控制成功/失败。"""

    def __init__(self, outcomes: dict[str, bool] | None = None, delay: float = 0.0):
        self.outcomes = outcomes or {}
        self._exec = ThreadPoolExecutor(max_workers=4)
        self.delay = delay

    def submit_task(self, task: Task):
        def run() -> TaskResult:
            if self.delay:
                import time

                time.sleep(self.delay)
            ok = self.outcomes.get(task.label(), True)
            return TaskResult(
                ok=ok,
                task=task,
                state="OK" if ok else "FAILED",
                error=None if ok else {"code": "FAKE_FAILED", "message": "boom"},
            )

        return self._exec.submit(run)

    def close(self) -> None:
        self._exec.shutdown(wait=True)


class TestDagValidation(unittest.TestCase):
    def test_unknown_dependency(self) -> None:
        tasks = [Task("m", name="a", depends_on=["ghost"])]
        with self.assertRaises(DagError) as ctx:
            validate(tasks)
        self.assertIn("不存在", str(ctx.exception))

    def test_cycle_detected(self) -> None:
        tasks = [
            Task("m", name="a", depends_on=["b"]),
            Task("m", name="b", depends_on=["a"]),
        ]
        with self.assertRaises(DagError) as ctx:
            validate(tasks)
        self.assertIn("环", str(ctx.exception))

    def test_duplicate_names(self) -> None:
        with self.assertRaises(DagError):
            validate([Task("m", name="a"), Task("m", name="a")])

    def test_topo_order_valid_and_stable(self) -> None:
        tasks = [
            Task("m", name="c", depends_on=["b"]),
            Task("m", name="a"),
            Task("m", name="b", depends_on=["a"]),
            Task("m", name="d"),
        ]
        order = [t.label() for t in topo_order(tasks)]
        pos = {name: i for i, name in enumerate(order)}
        for t in tasks:
            for dep in t.depends_on:
                self.assertLess(pos[dep], pos[t.label()], f"{dep} 应在 {t.label()} 之前")
        self.assertEqual(order, [t.label() for t in topo_order(tasks)], "拓扑序必须稳定")


class TestRunDag(unittest.TestCase):
    def test_failure_propagates_to_downstream(self) -> None:
        tasks = [
            Task("m", name="lit"),
            Task("m", name="spec", depends_on=["lit"]),
            Task("m", name="fit", depends_on=["spec"]),
            Task("m", name="other"),
        ]
        pool = FakePool({"spec": False})
        try:
            results = run_dag(pool, tasks, max_workers=2)
        finally:
            pool.close()
        by_name = {r.task.label(): r for r in results}
        self.assertTrue(by_name["lit"].ok)
        self.assertFalse(by_name["spec"].ok)
        self.assertEqual(by_name["spec"].state, "FAILED")
        self.assertEqual(by_name["fit"].state, "SKIPPED")
        self.assertEqual(by_name["fit"].error["code"], "PYBMA_UPSTREAM_FAILED")
        self.assertIn("spec", by_name["fit"].error["upstream"])
        self.assertTrue(by_name["other"].ok, "无依赖任务不应被牵连")

    def test_skip_is_transitive(self) -> None:
        tasks = [
            Task("m", name="a"),
            Task("m", name="b", depends_on=["a"]),
            Task("m", name="c", depends_on=["b"]),
        ]
        pool = FakePool({"a": False})
        try:
            results = run_dag(pool, tasks, max_workers=2)
        finally:
            pool.close()
        by_name = {r.task.label(): r for r in results}
        self.assertEqual(by_name["b"].state, "SKIPPED")
        self.assertEqual(by_name["c"].state, "SKIPPED", "跳过的下游也要继续传播")
        self.assertIn("b", by_name["c"].error["upstream"])

    def test_respects_concurrency_cap(self) -> None:
        tasks = [Task("m", name=f"t{i}") for i in range(6)]
        active = {"now": 0, "max": 0}
        lock = threading.Lock()

        class CountingPool(FakePool):
            def submit_task(self, task):
                def run():
                    with lock:
                        active["now"] += 1
                        active["max"] = max(active["max"], active["now"])
                    import time

                    time.sleep(0.05)
                    with lock:
                        active["now"] -= 1
                    return TaskResult(ok=True, task=task, state="OK")

                return self._exec.submit(run)

        pool = CountingPool()
        try:
            results = run_dag(pool, tasks, max_workers=2)
        finally:
            pool.close()
        self.assertEqual(len(results), 6)
        self.assertLessEqual(active["max"], 2, f"并发度超过上限：{active['max']}")


if __name__ == "__main__":
    unittest.main(verbosity=2)
