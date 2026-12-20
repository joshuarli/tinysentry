"""Linux process tests for the shared Django and Snuba supervisor."""

import os
import signal
import subprocess
import sys
import time
import unittest
from types import FrameType
from uuid import uuid4

from patches.sentry.prefork import fork_worker


def run_worker(scenario: str) -> None:
    name = uuid4().hex
    (command,) = fork_worker({name: [scenario]})
    signal.alarm(6)
    if command == "shutdown":
        os.kill(os.getppid(), signal.SIGTERM)
        signal.pause()
    if command in ("pool", "shutdown-pool", "drain-pool"):
        ready, started = os.pipe()
        worker = os.getpid()
        if os.fork() == 0:
            def terminate(signum: int, frame: FrameType | None) -> None:
                print("pool terminated", flush=True)
                os._exit(0)

            signal.signal(signal.SIGTERM, terminate)
            signal.alarm(6)
            os.write(started, b"1")
            if command == "drain-pool":
                while os.getppid() == worker:
                    time.sleep(0.01)
                time.sleep(0.1)
                os._exit(0)
            signal.pause()
        os.close(started)
        if os.read(ready, 1) != b"1":
            raise RuntimeError("pool failed to start")
        if command != "pool":
            os.kill(os.getppid(), signal.SIGTERM)
            signal.pause()
    print("worker ready", flush=True)
    os._exit(2)


@unittest.skipUnless(sys.platform == "linux", "requires Linux /proc and sigwait")
class SupervisorTests(unittest.TestCase):
    def supervise(self, scenario: str, recovery: str = "once") -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, "-B", "-m", "tests.test_prefork", scenario],
            env={**os.environ, "TINYSENTRY_CHILD_RECOVERY": recovery},
            capture_output=True,
            text=True,
            timeout=10,
        )

    def test_repeated_exit(self) -> None:
        result = self.supervise("exit")
        self.assertEqual(result.returncode, 1, result)
        self.assertIn("exited unexpectedly", result.stderr)
        self.assertEqual(result.stdout.count("worker ready"), 2)
        self.assertEqual(result.stdout.count("replacing "), 1)

    def test_default_stops_on_first_exit(self) -> None:
        result = self.supervise("exit", "off")
        self.assertEqual(result.returncode, 1, result)
        self.assertIn("exited unexpectedly", result.stderr)
        self.assertEqual(result.stdout.count("worker ready"), 1)
        self.assertNotIn("replacing ", result.stdout)

    def test_surviving_pool_blocks_replacement(self) -> None:
        result = self.supervise("pool")
        self.assertEqual(result.returncode, 1, result)
        self.assertIn("left a live process group", result.stderr)
        self.assertNotIn("replacing ", result.stdout)
        self.assertIn("pool terminated", result.stdout)

    def test_shutdown_reports_orphans(self) -> None:
        result = self.supervise("shutdown-pool")
        self.assertEqual(result.returncode, 1, result)
        self.assertIn("shutdown failed", result.stderr)
        self.assertIn("pool terminated", result.stdout)
        self.assertNotIn("replacing ", result.stdout)

    def test_shutdown_allows_pool_to_drain(self) -> None:
        result = self.supervise("drain-pool")
        self.assertEqual(result.returncode, -signal.SIGTERM, result)
        self.assertNotIn("pool terminated", result.stdout)

    def test_shutdown(self) -> None:
        result = self.supervise("shutdown")
        self.assertEqual(result.returncode, -signal.SIGTERM, result)
        self.assertIn("stopping consumers on SIGTERM", result.stderr)
        self.assertNotIn("replacing ", result.stdout)


if __name__ == "__main__":
    run_worker(sys.argv[1])
