"""pybma 单元测试（不需要 MATLAB）。

用两个假件把真代码路径跑通：

* ``FakeServer``   —— 一个只读 inbox / 写 outbox 的线程，验证文件协议本身
* ``DummyProcess`` —— 一个真子进程，充当 state.json 里的 pid，验证超时杀进程树

运行：``python -m unittest discover -s tests -v``
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import threading
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from pybma.client import MatlabClient  # noqa: E402
from pybma.errors import BmaServerError, BmaTimeout  # noqa: E402
from pybma.pool import MatlabPool  # noqa: E402
from pybma.protocol import (  # noqa: E402
    atomic_write_json,
    ensure_layout,
    pid_alive,
    read_json,
    server_root,
)
from pybma.tasks import Task, run_task  # noqa: E402

TOKEN = "test-token-0123456789"


class FakeServer(threading.Thread):
    """极简服务器：读 inbox，写 outbox；可选地"装死"以触发超时。"""

    def __init__(self, srv_dir: Path, token: str, reply: bool = True):
        super().__init__(daemon=True)
        self.srv = srv_dir
        self.token = token
        self.reply = reply
        self._stop = threading.Event()
        self.seen: list[str] = []

    def run(self) -> None:
        inbox = self.srv / "inbox"
        outbox = self.srv / "outbox"
        while not self._stop.is_set():
            for path in list(inbox.glob("*.json")):
                req = read_json(path)
                if not isinstance(req, dict):
                    continue
                self.seen.append(str(req.get("method")))
                if not self.reply:
                    try:
                        path.unlink()
                    except OSError:
                        pass
                    continue
                ok = req.get("token") == self.token
                resp = {
                    "id": req.get("id"),
                    "ok": ok,
                    "elapsed_ms": 1.0,
                    "result": {"pong": True, "method": req.get("method")}
                    if ok
                    else None,
                    "error": None
                    if ok
                    else {"code": "BMA_AUTH", "message": "token mismatch"},
                }
                atomic_write_json(outbox / f"{req.get('id')}.json", resp)
                try:
                    path.unlink()
                except OSError:
                    pass
            time.sleep(0.01)

    def stop(self) -> None:
        self._stop.set()


class DummyProcess:
    """真子进程，用来当 state.json 的 pid（让 pid_alive/杀树路径真实可测）。"""

    def __init__(self) -> None:
        self.proc = subprocess.Popen(
            [sys.executable, "-c", "import time; time.sleep(120)"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

    @property
    def pid(self) -> int:
        return self.proc.pid

    def kill(self) -> None:
        if self.proc.poll() is None:
            self.proc.kill()
            self.proc.wait(timeout=5)


class TestProtocol(unittest.TestCase):
    def test_atomic_write_roundtrip(self) -> None:
        tmp = ROOT / ".tmp-tests" / "proto"
        ensure_layout(tmp)
        target = tmp / "outbox" / "a.json"
        atomic_write_json(target, {"id": "a", "ok": True, "中文": "保留"})
        self.assertEqual(read_json(target)["中文"], "保留")
        self.assertIsNone(read_json(tmp / "outbox" / "missing.json"))

    def test_pid_alive(self) -> None:
        self.assertTrue(pid_alive(os.getpid()))
        self.assertFalse(pid_alive(0))
        self.assertFalse(pid_alive(999999))


class TestClientProtocol(unittest.TestCase):
    def setUp(self) -> None:
        self.work = ROOT / ".tmp-tests" / f"client-{os.getpid()}-{id(self)}"
        self.work.mkdir(parents=True, exist_ok=True)
        self.client = MatlabClient(self.work, project_root=ROOT, call_timeout_s=5.0)
        self.client.token = TOKEN
        self.srv = server_root(self.work, "server")
        ensure_layout(self.srv)
        self.dummy = DummyProcess()
        atomic_write_json(
            self.srv / "state.json",
            {"pid": self.dummy.pid, "token": TOKEN, "running": True, "work_dir": str(self.work)},
        )
        self.server = FakeServer(self.srv, TOKEN)
        self.server.start()

    def tearDown(self) -> None:
        self.server.stop()
        self.dummy.kill()

    def test_call_roundtrip(self) -> None:
        out = self.client.call("server.ping", {})
        self.assertTrue(out["result"]["pong"])
        self.assertEqual(self.server.seen, ["server.ping"])

    def test_request_shape_matches_matlab(self) -> None:
        captured = {}
        orig = atomic_write_json

        def spy(path, obj):
            if "inbox" in str(path):
                captured.update(obj)
            return orig(path, obj)

        import pybma.client as client_mod

        client_mod.atomic_write_json = spy
        try:
            self.client.call("spec.validate", {"spec_path": "x.json"})
        finally:
            client_mod.atomic_write_json = orig
        self.assertEqual(captured["schema"], "bma.rpc.v1")
        self.assertEqual(captured["token"], TOKEN)
        self.assertEqual(captured["method"], "spec.validate")
        self.assertEqual(captured["work_dir"], str(self.work))
        self.assertIn("timeout_s", captured)
        self.assertTrue(captured["id"].startswith("r-"))

    def test_token_mismatch_is_auth_error(self) -> None:
        # 正常路径下 client 会 attach 并采用 state.json 里的 token，
        # 所以这里跳过 attach，直接验证"服务器回 BMA_AUTH"时客户端的处理。
        self.client.ensure_server = lambda allow_spawn=True: {  # type: ignore[assignment]
            "pid": self.dummy.pid,
            "token": TOKEN,
        }
        self.client.token = "wrong-token"
        from pybma.errors import BmaError

        with self.assertRaises(BmaError) as ctx:
            self.client.call("server.ping", {})
        self.assertEqual(ctx.exception.code, "BMA_AUTH")
        self.assertTrue(ctx.exception.retryable)


class TestTimeoutKillsServer(unittest.TestCase):
    def test_timeout_kills_pid_tree(self) -> None:
        work = ROOT / ".tmp-tests" / f"timeout-{os.getpid()}-{id(self)}"
        work.mkdir(parents=True, exist_ok=True)
        srv = server_root(work, "server")
        ensure_layout(srv)
        dummy = DummyProcess()
        try:
            atomic_write_json(
                srv / "state.json",
                {"pid": dummy.pid, "token": TOKEN, "running": True, "work_dir": str(work)},
            )
            client = MatlabClient(work, project_root=ROOT, call_timeout_s=0.6)
            client.token = TOKEN
            server = FakeServer(srv, TOKEN, reply=False)
            server.start()
            try:
                with self.assertRaises(BmaTimeout):
                    client.call("model.simulate", {}, timeout_s=0.6)
            finally:
                server.stop()
            time.sleep(0.5)
            self.assertIsNotNone(dummy.proc.poll(), "超时后应杀掉服务器进程")
        finally:
            dummy.kill()


class FakeClient:
    """给 tasks 用的可控 client。"""

    def __init__(self, failures: list[Exception]):
        self.failures = list(failures)
        self.calls = 0

    def call(self, method, params=None, timeout_s=None, run_dir=None):
        self.calls += 1
        if self.failures:
            raise self.failures.pop(0)
        return {"result": {"ok": True}, "elapsed_ms": 1.0}


class TestTaskPolicy(unittest.TestCase):
    def test_retry_on_server_exited(self) -> None:
        client = FakeClient([BmaServerError("BMA_SERVER_EXITED", "died")])
        res = run_task(client, Task(method="m", max_attempts=2))
        self.assertTrue(res.ok)
        self.assertEqual(res.attempts, 2)

    def test_no_retry_on_timeout(self) -> None:
        client = FakeClient([BmaTimeout("slow")])
        res = run_task(client, Task(method="m", max_attempts=3))
        self.assertFalse(res.ok)
        self.assertEqual(res.attempts, 1)
        self.assertEqual(res.state, "TIMEOUT")
        self.assertEqual(client.calls, 1)

    def test_degraded_timeout_retry(self) -> None:
        client = FakeClient([BmaTimeout("slow")])
        res = run_task(
            client, Task(method="m", max_attempts=2, retry_on_timeout_with=30.0)
        )
        self.assertTrue(res.ok)
        self.assertEqual(res.attempts, 2)


class TestPool(unittest.TestCase):
    def test_round_robin_and_ordering(self) -> None:
        pool = MatlabPool(ROOT / ".tmp-tests" / f"pool-{os.getpid()}", n=3)
        pool.close()
        # 用假 client 替换真实服务器，避免启动 MATLAB
        used: list[int] = []

        class Recorder:
            def __init__(self, idx: int):
                self.idx = idx

            def call(self, method, params=None, timeout_s=None, run_dir=None):
                used.append(self.idx)
                time.sleep(0.01)
                return {"result": {"echo": params}, "elapsed_ms": 1.0}

        pool = MatlabPool.__new__(MatlabPool)
        import queue
        from concurrent.futures import ThreadPoolExecutor

        pool.clients = [Recorder(i) for i in range(3)]  # type: ignore[list-item]
        pool._slots = queue.Queue()
        for i in range(3):
            pool._slots.put(i)
        pool._executor = ThreadPoolExecutor(max_workers=3)
        pool._closed = False
        pool._lock = threading.Lock()

        results = pool.map("m", [{"i": i} for i in range(6)])
        pool.close()
        self.assertEqual([r["result"]["echo"]["i"] for r in results], list(range(6)))
        self.assertEqual(sorted(used), [0, 0, 1, 1, 2, 2])


class TestArtifacts(unittest.TestCase):
    """产物索引：只读文件，不启动 MATLAB。"""

    def setUp(self) -> None:
        self.root = ROOT / ".tmp-tests" / f"art-{os.getpid()}-{id(self)}"
        self.run = self.root / ".bma" / "runs" / "r-test"
        for d in ("models/m1", "fits/f1", "fits/s1", "artifacts", "figures", "data", "report"):
            (self.run / d).mkdir(parents=True, exist_ok=True)
        (self.run / "run.json").write_text(
            json.dumps({"run_id": "r-test", "agent_version": "0.18.3",
                        "created_at": "2026-12-01T00:00:00+08:00"}),
            encoding="utf-8",
        )
        (self.run / "models" / "m1" / "spec.json").write_text(
            json.dumps({"name": "m1", "title": "测试模型", "kind": "ode",
                        "variables": [{"id": "x"}, {"id": "y"}],
                        "parameters": [{"id": "k"}]}),
            encoding="utf-8",
        )
        (self.run / "fits" / "f1" / "fit.json").write_text(
            json.dumps({"fit_id": "f1", "metrics": {"r2": 0.99, "rmse": 0.1},
                        "params": [{"id": "k"}]}),
            encoding="utf-8",
        )
        (self.run / "fits" / "s1" / "sensitivity.csv").write_text("param,index\nk,0.5\n", encoding="utf-8")
        (self.run / "artifacts" / "a.json").write_text("{}", encoding="utf-8")
        (self.run / "figures" / "f.png").write_bytes(b"\x89PNG")
        (self.run / "report" / "report.html").write_text("<html></html>", encoding="utf-8")

    def test_scan_models_fits_sensitivity(self) -> None:
        from pybma.artifacts import scan_run

        idx = scan_run(self.run)
        self.assertEqual(idx.run_id, "r-test")
        self.assertEqual(len(idx.models), 1)
        self.assertEqual(idx.models[0]["n_states"], 2)
        self.assertEqual(idx.models[0]["n_params"], 1)
        self.assertEqual(idx.fits[0]["r2"], 0.99)
        self.assertEqual(len(idx.sensitivities), 1, "sensitivity.csv 不应被当作参数拟合")
        self.assertEqual(idx.counts.get("figure"), 1)
        self.assertIsNotNone(idx.models[0]["spec_sha256"], "默认应计算 sha256")

    def test_digest_and_sqlite(self) -> None:
        from pybma.artifacts import digest, scan_run, write_sqlite

        idx = scan_run(self.run)
        d = digest(idx)
        self.assertEqual(d["run_id"], "r-test")
        self.assertIn("report/report.html", d["report"])
        self.assertEqual(d["n_artifacts"], 1)

        import sqlite3

        db = self.root / "index.sqlite"
        info = write_sqlite([idx], db)
        self.assertEqual(info["runs"], 1)
        conn = sqlite3.connect(db)
        try:
            self.assertEqual(conn.execute("select name, n_states from models").fetchall(), [("m1", 2)])
            self.assertEqual(conn.execute("select fit_id, r2 from fits").fetchall(), [("f1", 0.99)])
        finally:
            conn.close()

    def test_list_runs_without_matlab(self) -> None:
        from pybma.artifacts import list_runs

        rows = list_runs(self.root)
        self.assertEqual([r["run_id"] for r in rows], ["r-test"])
        self.assertEqual(rows[0]["models"], ["m1"])
        self.assertTrue(rows[0]["report"])


class TestRunDirParam(unittest.TestCase):
    """dispatch 读 params.run_dir（server/dispatch.m:ensureRun），不是请求信封。"""

    def test_run_dir_goes_into_params(self) -> None:
        work = ROOT / ".tmp-tests" / f"rundir-{os.getpid()}-{id(self)}"
        work.mkdir(parents=True, exist_ok=True)
        srv = server_root(work, "server")
        ensure_layout(srv)
        dummy = DummyProcess()
        try:
            atomic_write_json(
                srv / "state.json",
                {"pid": dummy.pid, "token": TOKEN, "running": True, "work_dir": str(work)},
            )
            client = MatlabClient(work, project_root=ROOT, call_timeout_s=5.0)
            client.token = TOKEN
            server = FakeServer(srv, TOKEN)
            server.start()
            captured = {}
            orig = atomic_write_json

            def spy(path, obj):
                if "inbox" in str(path):
                    captured.update(obj)
                return orig(path, obj)

            import pybma.client as client_mod

            client_mod.atomic_write_json = spy
            try:
                client.call("model.simulate", {}, run_dir=".bma/runs/abc")
            finally:
                client_mod.atomic_write_json = orig
                server.stop()
                dummy.kill()
            self.assertEqual(captured["params"].get("run_dir"), ".bma/runs/abc")
        finally:
            dummy.kill()


class TestJournalAndPlan(unittest.TestCase):
    def test_journal_resume_semantics(self) -> None:
        from pybma.journal import Journal

        path = ROOT / ".tmp-tests" / f"journal-{os.getpid()}-{id(self)}" / "j.jsonl"
        j = Journal(path)
        j.record("a", True, elapsed_ms=1)
        j.record("b", False, state="TIMEOUT")
        j.record("b", True, state="OK")  # 后者覆盖前者
        self.assertEqual(j.completed(), {"a", "b"})
        self.assertEqual(j.pending(["a", "b", "c"]), ["c"])
        self.assertEqual(j.latest()["b"]["state"], "OK")

    def test_recommend_workers_math(self) -> None:
        from pybma.sysinfo import recommend_workers

        self.assertEqual(recommend_workers(available_gb=16)["recommended_workers"], 4)
        self.assertEqual(recommend_workers(available_gb=2)["recommended_workers"], 1)
        self.assertEqual(recommend_workers(available_gb=200, cap=8)["recommended_workers"], 8)

    def test_pool_submit_task(self) -> None:
        from concurrent.futures import ThreadPoolExecutor
        import queue as queue_mod

        from pybma.pool import MatlabPool

        class OK:
            def call(self, method, params=None, timeout_s=None, run_dir=None):
                return {"result": {"ok": True}, "elapsed_ms": 0.5}

        pool = MatlabPool.__new__(MatlabPool)
        pool.clients = [OK(), OK()]  # type: ignore[list-item]
        pool._slots = queue_mod.Queue()
        pool._slots.put(0)
        pool._slots.put(1)
        pool._executor = ThreadPoolExecutor(max_workers=2)
        pool._closed = False
        pool._lock = threading.Lock()

        res = pool.submit_task(Task(method="m", name="t1")).result()
        pool.close()
        self.assertTrue(res.ok)
        self.assertEqual(res.task.label(), "t1")


class TestSchedule(unittest.TestCase):
    def test_makespan_list_scheduling(self) -> None:
        from pybma.schedule import makespan

        self.assertEqual(makespan([3, 1, 2], 2), 3.0)      # A:3  B:1→3
        self.assertEqual(makespan([5], 4), 5.0)
        self.assertEqual(makespan([1, 1, 1, 1], 2), 2.0)
        self.assertEqual(makespan([], 3), 0.0)

    def test_cost_model_fallbacks(self) -> None:
        from pybma.schedule import CostModel, DEFAULT_MS

        model = CostModel()
        self.assertEqual(model.predict("m", "k")[1], "default")
        self.assertEqual(model.predict("m", "k")[0], DEFAULT_MS)

        model.observe("m", "k1", 1000)
        model.observe("m", "k1", 3000)
        self.assertEqual(model.predict("m", "k1"), (2000.0, "exact"))
        self.assertEqual(model.predict("m", "other")[1], "method-median")
        self.assertEqual(model.predict("n", "x")[1], "global-median")

    def test_lpt_order_is_descending_and_stable(self) -> None:
        from pybma.schedule import CostModel, lpt_order

        model = CostModel()
        model.by_method = {"slow": [100.0], "fast": [1.0], "mid": [10.0]}
        tasks = [
            Task(method="fast", name="f1"),
            Task(method="slow", name="s1"),
            Task(method="mid", name="m1"),
            Task(method="fast", name="f2"),
        ]
        names = [t.label() for t in lpt_order(tasks, model)]
        self.assertEqual(names, ["s1", "m1", "f1", "f2"], "长的先派，同耗时保持原序")

    def test_plan_batch_plateau_and_best_n(self) -> None:
        from pybma.schedule import CostModel, plan_batch

        model = CostModel()
        model.by_method = {"long": [163_000.0], "s": [4_000.0], "m": [29_000.0]}
        tasks = [Task(method="s"), Task(method="m"), Task(method="long")]
        out = plan_batch(tasks, model, n_max=4)
        self.assertEqual(out["n_tasks"], 3)
        self.assertEqual(out["table"][0]["lpt_makespan_s"], 196.0)   # n=1 全串行
        # n=2 起被 163 s 的长任务封顶
        self.assertAlmostEqual(out["table"][1]["lpt_makespan_s"], 163.0, places=1)
        self.assertEqual(out["best_n"], 2)
        self.assertEqual(out["plateau_n"], 2)


class TestAutoN(unittest.TestCase):
    def test_load_tasks_and_defaults(self) -> None:
        from pybma.cli import _load_tasks

        path = ROOT / ".tmp-tests" / f"tasks-{os.getpid()}-{id(self)}.json"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(
            json.dumps([
                {"name": "a", "method": "m1", "params": {"x": 1}},
                {"method": "m2"},
            ]),
            encoding="utf-8",
        )
        tasks = _load_tasks(str(path), default_timeout=42)
        self.assertEqual(tasks[0].label(), "a")
        self.assertEqual(tasks[0].params, {"x": 1})
        self.assertEqual(tasks[0].timeout_s, 42)
        self.assertEqual(tasks[1].label(), "m2#1", "缺 name 时用 method#i，保证 resume 稳定")

    def test_stratified_sample(self) -> None:
        from pybma.cli import _stratified_sample

        tasks = [Task("a"), Task("b"), Task("a"), Task("b"), Task("a")]
        self.assertEqual([t.method for t in _stratified_sample(tasks, 1)], ["a", "b"])
        self.assertEqual([t.method for t in _stratified_sample(tasks, 2)], ["a", "b", "a", "b"])

    def test_auto_n_warm_uses_plateau(self) -> None:
        import types

        from pybma.cli import _auto_n

        journal = ROOT / ".tmp-tests" / f"j-{os.getpid()}-{id(self)}.jsonl"
        journal.parent.mkdir(parents=True, exist_ok=True)
        from pybma.schedule import params_key

        k_long, k_short = params_key({"i": 1}), params_key({"i": 2})
        rows = [
            {"name": "long", "method": "m", "params_key": k_long, "ok": True, "elapsed_ms": 163_000},
            {"name": "short", "method": "m", "params_key": k_short, "ok": True, "elapsed_ms": 4_000},
        ]
        journal.write_text("\n".join(json.dumps(r) for r in rows) + "\n", encoding="utf-8")
        tasks = [Task("m", params={"i": 1}, name="long"), Task("m", params={"i": 2}, name="short")]
        n = _auto_n(tasks, str(journal), types.SimpleNamespace(max_workers=4))
        self.assertEqual(n, 1, "一个长任务封顶时，1 个 worker 就够（plateau=1）")

    def test_auto_n_cold_falls_back(self) -> None:
        import types

        from pybma.cli import _auto_n

        tasks = [Task("m", name=f"t{i}") for i in range(4)]
        n = _auto_n(tasks, str(ROOT / ".tmp-tests" / "missing.jsonl"), types.SimpleNamespace(max_workers=4))
        self.assertGreaterEqual(n, 1)
        self.assertLessEqual(n, 4)


class TestDigest(unittest.TestCase):
    def _results(self):
        from pybma.tasks import Task, TaskResult

        return [
            TaskResult(ok=True, task=Task("model.simulate", name="sim_a"),
                       elapsed_ms=5962.0, wall_ms=6000.0, attempts=1, state="OK"),
            TaskResult(ok=True, task=Task("fit.estimate", name="fit_b"),
                       elapsed_ms=24672.0, wall_ms=25000.0, attempts=1, state="OK"),
            TaskResult(ok=False, task=Task("fit.estimate", name="fit_c"),
                       elapsed_ms=0.0, wall_ms=600000.0, attempts=1, state="TIMEOUT",
                       error={"code": "BMA_TIMEOUT", "message": "too slow"}),
        ]

    def test_build_and_markdown(self) -> None:
        from pybma.report import build_digest, to_markdown

        dg = build_digest(self._results(), work_dir="W", n_workers=2)
        self.assertEqual(dg["n_tasks"], 3)
        self.assertEqual(dg["n_ok"], 2)
        self.assertEqual(dg["n_failed"], 1)
        self.assertEqual(dg["slowest"][0]["name"], "fit_b")
        self.assertEqual(dg["by_state"], {"OK": 2, "TIMEOUT": 1})

        md = to_markdown(dg, runs=[{"run_id": "r1", "models": ["m"], "fits": [], "report": True, "size_mb": 1.2}])
        self.assertIn("成功 2，失败 1", md)
        self.assertIn("2 个工作区", md)
        self.assertIn("### 失败任务（未隐藏）", md)
        self.assertIn("BMA_TIMEOUT", md)
        self.assertIn("| r1 | m |", md)

    def test_from_journal_roundtrip(self) -> None:
        from pybma.report import build_digest_from_journal, write_digest, to_markdown

        path = ROOT / ".tmp-tests" / f"rpt-{os.getpid()}-{id(self)}" / "j.jsonl"
        path.parent.mkdir(parents=True, exist_ok=True)
        rows = [
            {"name": "a", "method": "m", "ok": True, "state": "OK", "elapsed_ms": 1000, "attempts": 1},
            {"name": "b", "method": "m", "ok": False, "state": "FAILED", "elapsed_ms": 0, "attempts": 2},
        ]
        path.write_text("\n".join(json.dumps(r) for r in rows) + "\n", encoding="utf-8")
        dg = build_digest_from_journal(path, work_dir=None)
        self.assertEqual((dg["n_ok"], dg["n_failed"]), (1, 1))
        self.assertIn("并发度未记录", to_markdown(dg))

        out = path.parent / "digest.json"
        paths = write_digest(dg, to_markdown(dg), out)
        self.assertTrue(Path(paths["json"]).is_file())
        self.assertTrue(Path(paths["markdown"]).is_file())
        self.assertEqual(json.loads(Path(paths["json"]).read_text(encoding="utf-8"))["n_tasks"], 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
