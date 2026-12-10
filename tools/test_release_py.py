#!/usr/bin/env python3
"""Tests of templates/mod-repo/skeleton/tools/release.py that need no network: a fake `gh` and a throwaway git repo.

    python3 -I tools/test_release_py.py [path/to/release.py]

Covers the two things that cannot be undone once a tag is public: wait_ci must wait for EVERY workflow of the commit and
fail if any fails (it used to watch only the first run), and publish must refuse a zip older than the Release commit.
"""
import json
import os
import stat
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RELEASE = os.path.abspath(sys.argv.pop(1)) if len(sys.argv) > 1 and sys.argv[1].endswith(".py") else os.path.normpath(
    os.path.join(HERE, "..", "templates", "mod-repo", "skeleton", "tools", "release.py"))

FAKE_GH = """#!/bin/sh
# fake gh: `gh run list ...` prints the next JSON of $FAKE_GH_DIR/seq (one file per call: 1.json, 2.json, ...; the last one repeats)
d="$FAKE_GH_DIR"; [ -f "$d/fail" ] && { echo "HTTP 401: bad credentials" >&2; exit 1; }
n=$(cat "$d/n" 2>/dev/null || echo 0); n=$((n + 1)); echo $n > "$d/n"
f="$d/$n.json"; [ -f "$f" ] || f="$d/last.json"
cat "$f"
"""


def load():
    """Imports release.py as a module from a throwaway cwd that has tools/mod.json (the script reads it on import)."""
    src = open(RELEASE, encoding="utf-8").read()
    ns = {"__name__": "release_under_test"}
    exec(compile(src, RELEASE, "exec"), ns)
    return ns


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        t = self.tmp.name
        os.makedirs(os.path.join(t, "tools"))
        json.dump({"name": "Toy"}, open(os.path.join(t, "tools", "mod.json"), "w"))
        self.bin = os.path.join(t, "bin")
        os.makedirs(self.bin)
        gh = os.path.join(self.bin, "gh")
        open(gh, "w").write(FAKE_GH)
        os.chmod(gh, os.stat(gh).st_mode | stat.S_IXUSR)
        self.seq = os.path.join(t, "seq")
        os.makedirs(self.seq)
        self.old = (os.getcwd(), os.environ.get("PATH", ""), os.environ.get("FAKE_GH_DIR"))
        os.chdir(t)
        os.environ["PATH"] = self.bin + os.pathsep + self.old[1]
        os.environ["FAKE_GH_DIR"] = self.seq
        self.ns = load()
        self.clock = 0.0
        self.ns["time"] = type("T", (), {"time": staticmethod(lambda: self.clock), "sleep": staticmethod(self.sleep)})

    def sleep(self, s):
        self.clock += s

    def tearDown(self):
        os.chdir(self.old[0])
        os.environ["PATH"] = self.old[1]
        if self.old[2] is None:
            os.environ.pop("FAKE_GH_DIR", None)
        else:
            os.environ["FAKE_GH_DIR"] = self.old[2]
        self.tmp.cleanup()

    def calls(self, *states):
        """states: lists of (workflow, status, conclusion[, id]); call N of `gh run list` gets states[N-1], the last one repeats."""
        for i, runs in enumerate(states, 1):
            data = [{"databaseId": (r[3] if len(r) > 3 else k), "workflowName": r[0], "status": r[1], "conclusion": r[2]}
                    for k, r in enumerate(runs, 1)]
            json.dump(data, open(os.path.join(self.seq, f"{i}.json"), "w"))
            if i == len(states):
                json.dump(data, open(os.path.join(self.seq, "last.json"), "w"))

    def test_single_workflow_that_passes(self):
        self.calls([("build", "completed", "success")])
        self.ns["wait_ci"]("abc")

    def test_waits_while_a_run_is_in_progress(self):
        self.calls([("build", "in_progress", "")], [("build", "in_progress", "")], [("build", "completed", "success")])
        self.ns["wait_ci"]("abc")

    def test_a_second_workflow_that_fails_blocks_the_tag(self):
        # the old code watched only the first run: build passes, validate fails, and the tag went out
        self.calls([("build", "completed", "success"), ("validate", "completed", "failure")])
        with self.assertRaises(SystemExit) as e:
            self.ns["wait_ci"]("abc")
        self.assertIn("validate (failure)", str(e.exception))

    def test_a_second_workflow_that_shows_up_late_is_waited_for(self):
        # the first run is already complete when it is seen; the second appears a few seconds later and fails
        self.calls([("build", "completed", "success")], [("build", "completed", "success")],
                   [("build", "completed", "success"), ("analyze", "completed", "failure")])
        with self.assertRaises(SystemExit) as e:
            self.ns["wait_ci"]("abc", settle=15)
        self.assertIn("analyze (failure)", str(e.exception))

    def test_a_second_workflow_still_running_is_waited_for(self):
        self.calls([("build", "completed", "success"), ("analyze", "in_progress", "")],
                   [("build", "completed", "success"), ("analyze", "completed", "success")])
        self.ns["wait_ci"]("abc")

    def test_skipped_runs_do_not_block(self):
        self.calls([("build", "completed", "success"), ("deploy", "completed", "skipped")])
        self.ns["wait_ci"]("abc")

    def test_a_flaky_build_re_run_to_green_does_not_block(self):
        # both runs are listed for the same commit; only the newest run of the workflow counts
        self.calls([("build", "completed", "failure", 10), ("build", "completed", "success", 11)])
        self.ns["wait_ci"]("abc")

    def test_the_newest_run_failing_blocks_even_if_an_older_one_passed(self):
        self.calls([("build", "completed", "success", 10), ("build", "completed", "failure", 11)])
        with self.assertRaises(SystemExit) as e:
            self.ns["wait_ci"]("abc")
        self.assertIn("build (failure)", str(e.exception))

    def test_a_gh_error_is_shown_and_stops_after_three_tries(self):
        open(os.path.join(self.seq, "fail"), "w").close()
        import io
        import contextlib
        out = io.StringIO()
        with contextlib.redirect_stdout(out), self.assertRaises(SystemExit) as e:
            self.ns["wait_ci"]("abc")
        self.assertIn("HTTP 401", out.getvalue())
        self.assertIn("cannot read the CI runs", str(e.exception))

    def test_the_timeout_comes_from_mod_json(self):
        self.calls([("build", "in_progress", "")])
        self.ns["CFG"]["ci_timeout"] = 30
        with self.assertRaises(SystemExit):
            self.ns["wait_ci"]("abc")
        self.assertLess(self.clock, 60)

    def test_no_run_at_all_gives_up_with_a_message(self):
        self.calls([])
        with self.assertRaises(SystemExit) as e:
            self.ns["wait_ci"]("abc", timeout=60)
        self.assertIn("no run was found", str(e.exception))

    def test_a_run_that_never_finishes_gives_up(self):
        self.calls([("build", "in_progress", "")])
        with self.assertRaises(SystemExit):
            self.ns["wait_ci"]("abc", timeout=120)


class StaleZipTest(unittest.TestCase):
    """publish must refuse dist/<Name>-X.Y.Z.zip older than the Release commit, before pushing anything."""

    def git(self, *a):
        env = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1")   # no user signing or hooks in the test
        return subprocess.run(["git", *a], cwd=self.t, capture_output=True, text=True, check=True, env=env).stdout.strip()

    def setUp(self):
        self.tmpd = tempfile.TemporaryDirectory()
        self.t = self.tmpd.name
        os.makedirs(os.path.join(self.t, "tools"))
        os.makedirs(os.path.join(self.t, "GameData", "Toy"))
        os.makedirs(os.path.join(self.t, "dist"))
        json.dump({"name": "Toy", "branch": "master"}, open(os.path.join(self.t, "tools", "mod.json"), "w"))
        open(os.path.join(self.t, "GameData", "Toy", "Toy.version"), "w").write(
            '{"NAME":"Toy","VERSION":{"MAJOR":1,"MINOR":2,"PATCH":3}}\n')
        open(os.path.join(self.t, "CHANGELOG.md"), "w").write("# Changelog\n\n## 1.2.3 (2026-01-01)\n\n- x\n")
        open(os.path.join(self.t, ".gitignore"), "w").write("dist/\n")
        open(os.path.join(self.t, "tools", "release-notes.py"), "w").write("print('notes')\n")
        self.git("init", "-q", "-b", "master")
        self.git("config", "user.email", "t@example.invalid")
        self.git("config", "user.name", "t")
        self.git("remote", "add", "github", "https://example.invalid/none.git")
        self.git("add", ".")
        self.git("commit", "-q", "-m", "Release 1.2.3")
        self.zip = os.path.join(self.t, "dist", "Toy-1.2.3.zip")
        open(self.zip, "wb").write(b"zip")
        self.cwd = os.getcwd()
        os.chdir(self.t)
        self.ns = load()
        self.ns["remote_tags"] = lambda: []                                  # no network
        self.ns["secret_scan"] = lambda: sys.exit("stopped at the secret scan")   # nothing is pushed in a test

    def tearDown(self):
        os.chdir(self.cwd)
        self.tmpd.cleanup()

    def test_zip_older_than_the_release_commit_is_refused(self):
        old = time.time() - 3600
        os.utime(self.zip, (old, old))
        with self.assertRaises(SystemExit) as e:
            self.ns["publish"](True)
        self.assertIn("older than the 'Release 1.2.3' commit", str(e.exception))

    def test_zip_built_after_the_commit_passes_this_check(self):
        new = time.time() + 5
        os.utime(self.zip, (new, new))
        # it goes on and stops at the (stubbed) secret scan, before any push: the stale-zip check did not stop it
        with self.assertRaises(SystemExit) as e:
            self.ns["publish"](True)
        self.assertEqual(str(e.exception), "stopped at the secret scan")


if __name__ == "__main__":
    unittest.main()
