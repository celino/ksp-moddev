#!/usr/bin/env python3
"""Tests of bin/moddev-wait with a log written by the test and a fake process (a copy of `sleep` under a unique name).

    python3 -I tools/test_moddev_wait.py [path/to/moddev-wait]

Covers waiting for a log line (only lines written after the start, the timeout) and --process-exit (the process goes
away, was never there, outlives the timeout; a pattern or --scene with it is a usage error).
"""
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
WAIT = os.path.abspath(sys.argv.pop(1)) if len(sys.argv) > 1 and not sys.argv[1].startswith("-") else os.path.normpath(
    os.path.join(HERE, "..", "bin", "moddev-wait"))


class WaitTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="moddev-wait-test ")
        self.log = os.path.join(self.dir, "KSP.log")
        self.procs = []

    def tearDown(self):
        for p in self.procs:
            if p.poll() is None:
                p.kill()
            p.wait()
        shutil.rmtree(self.dir)

    def wait(self, *args, timeout=60):
        """Runs moddev-wait; returns (exit code, output)."""
        r = subprocess.run([sys.executable, "-I", WAIT, *args], capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout + r.stderr

    def fake(self, seconds):
        """Starts a process with a name of its own (pgrep -x sees the file name, at most 15 characters)."""
        name = "mwt" + uuid.uuid4().hex[:10]
        exe = os.path.join(self.dir, name)
        shutil.copy(shutil.which("sleep"), exe)
        self.procs.append(subprocess.Popen([exe, str(seconds)]))
        time.sleep(0.3)
        return name

    # ---- a log line: what already worked ----
    def test_pattern_sees_only_new_lines(self):
        with open(self.log, "w") as f:
            f.write("[TestDriver] RESULT PASS (old round)\n")
        writer = subprocess.Popen(["bash", "-c", 'sleep 1.5; echo "[TestDriver] RESULT PASS (1 of 1)" >> "$1"', "_", self.log])
        self.procs.append(writer)
        rc, out = self.wait("--log", self.log, "--no-process-check", "--timeout", "15", r"RESULT PASS \(1 of 1\)")
        self.assertEqual(rc, 0, out)
        self.assertRegex(out, r"^ok \d+s: \[TestDriver\] RESULT PASS \(1 of 1\)")

    def test_pattern_timeout(self):
        open(self.log, "w").close()
        rc, out = self.wait("--log", self.log, "--no-process-check", "--timeout", "2", "never written")
        self.assertEqual(rc, 1, out)
        self.assertTrue(out.startswith("timeout"), out)

    # ---- --process-exit ----
    def test_process_exit_waits_until_gone(self):
        # the fake stays a zombie (its parent, this test, has not reaped it yet): the program is gone, and that counts
        name = self.fake(3)
        t0 = time.time()
        rc, out = self.wait("--process-exit", name, "--timeout", "20")
        self.assertEqual(rc, 0, out)
        self.assertGreaterEqual(time.time() - t0, 1.5, "returned while the process was still there: " + out)
        self.assertIn(name + " exited", out)

    def test_process_exit_not_running(self):
        rc, out = self.wait("--process-exit", "mwt" + uuid.uuid4().hex[:10], "--timeout", "5")
        self.assertEqual(rc, 0, out)
        self.assertIn("was not running", out)

    def test_process_exit_timeout(self):
        name = self.fake(60)
        rc, out = self.wait("--process-exit", name, "--timeout", "2")
        self.assertEqual(rc, 1, out)
        self.assertTrue(out.startswith("timeout"), out)
        self.assertIn("still running", out)

    def test_process_exit_with_pattern_or_scene_is_a_usage_error(self):
        for extra in (["RESULT"], ["--scene", "MAINMENU"]):
            rc, out = self.wait("--process-exit", "KSP.x86_64", *extra, "--timeout", "2")
            self.assertEqual(rc, 2, out)
            self.assertIn("--process-exit", out)


if __name__ == "__main__":
    unittest.main(verbosity=1)
