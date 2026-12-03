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


if __name__ == "__main__":
    unittest.main(verbosity=2)
