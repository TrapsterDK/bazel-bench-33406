"""Runs run.py against a stand-in for Bazel, to check what it measures and how it judges."""

import contextlib
import functools
import io
import itertools
import os
import pathlib
import sys
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True
import run

STUB = '''#!{python}
import gzip, json, os, pathlib, shutil, sys, time

fix = pathlib.Path(sys.argv[0]).name == "fix"
fault = os.environ["FAULT"]
base = pathlib.Path(sys.argv[2].split("=", 1)[1])
args = sys.argv[3:]
out = base / "execroot/_main/bazel-out"
crate = base / "external/+http_archive+some-sys"
if args[0] == "clean":
    shutil.rmtree(out, ignore_errors=True)
elif args[0] == "info":
    with open(base / "server.log", "a") as log:
        log.write("x could not be hardlinked\\n" if fault == "copies" else "")
    print(base / "server.log")
elif args[0] == "build" and "--nobuild" in args:
    crate.mkdir(parents=True, exist_ok=True)
    (crate / "a.h").write_text("a")
elif args[0] == "build" and (fault == "broken" or fix and fault == "broken by the change"):
    sys.exit(1)
elif args[0] == "build":
    if "--sandbox_debug" in args:
        kept = base / "sandbox/hardlink-sandbox/1/execroot/_main/synthetic/small"
        shutil.rmtree(base / "sandbox", ignore_errors=True)
        kept.parent.mkdir(parents=True)
        if fix and fault != "unlinked":
            kept.symlink_to(crate)
        else:
            kept.mkdir()
    for arg in args:
        if arg.startswith("--profile="):
            seconds = 1 if fix and fault != "staging" else 4
            events = [dict(name="sandbox.createInputs", dur=seconds * 1e6)] * 2
            events += [dict(name="sandbox.delete", dur=seconds * 1e5), dict(name="process_name")]
            with gzip.open(arg.split("=", 1)[1], "wt") as file:
                json.dump(dict(traceEvents=events), file)
            time.sleep(0.02 if fix and fault != "slow" else 0.3)
    trash = base / "sandbox/_moved_trash_dir"
    shutil.rmtree(trash, ignore_errors=True)
    if fault in ("left", "stuck") and fix or fault == "left by base" and not fix:
        if any(arg.startswith("--profile=") for arg in args):
            (trash / "7").mkdir(parents=True)
            (trash / "7/in.txt").write_text("")
            if fault != "stuck":
                with open(base / "server.log", "a") as log:
                    log.write(f"Failed to delete tree {{trash}}/7 (originally x) asynchronously\\nAccess is denied.\\n")
    out.mkdir(parents=True, exist_ok=True)
    (out / "stable").write_text("changed" if fix and fault == "output" else "same")
    (out / "time").write_text(str(time.time_ns()))
    if fix and fault == "extra":
        (out / "extra").write_text("")
    if fix and fault == "source":
        (crate / "generated.h").write_text("")
    ran = 0 if fault == "local" else 64
    print(f"INFO: 70 processes: 6 internal, {{ran}} hardlink-sandbox.", file=sys.stderr)
'''


class SelfTest(unittest.TestCase):
    def drive(self, fault="", *flags):
        with tempfile.TemporaryDirectory() as directory, contextlib.chdir(directory):
            for name in ("base", "fix"):
                pathlib.Path(name).write_text(STUB.format(python=sys.executable))
                os.chmod(name, 0o755)
            output = io.StringIO()
            with (mock.patch.dict(os.environ, FAULT=fault),
                  mock.patch.object(sys, "argv", ["run.py", "base", "fix", "m", "--pairs=2", *flags]),
                  mock.patch.object(run, "machine_cpu", lambda: 0.0),
                  mock.patch.object(run, "write_sources", functools.partial(run.write_sources, files=2)),
                  contextlib.redirect_stdout(output)):
                run.main()
            summary = pathlib.Path("summary.md").read_text()
            self.assertIn(summary.splitlines()[0], output.getvalue())
            return summary

    def fails(self, fault, reason):
        summary = self.drive(fault)
        self.assertIn("## synthetic: FAIL", summary)
        self.assertIn(reason, summary)

    def test_pass(self):
        summary = self.drive()
        self.assertIn("## synthetic: PASS", summary)
        self.assertIn("## rust: PASS", summary)
        self.assertIn("staging +75.0% less", summary)
        self.assertIn("| sandbox.createInputs, sum of slots, s | 8.00 | 2.00 |", summary)
        self.assertIn("1 of them ignored since they also differ between builds without the change: time", summary)

    def test_one_case(self):
        summary = self.drive("", "--cases=rust")
        self.assertIn("## rust: PASS", summary)
        self.assertNotIn("synthetic", summary)

    def test_broken_build(self):
        with self.assertRaisesRegex(run.Invalid, "benchmark error, the synthetic case is broken without"):
            self.drive("broken")
        with self.assertRaisesRegex(run.BuildFailed, "fix: bazel build failed"):
            self.drive("broken by the change")

    def test_staging(self):
        self.fails("staging", "staging fell by less than 40%")

    def test_output(self):
        self.fails("output", "1 outputs differ: stable")

    def test_extra_output(self):
        self.fails("extra", "1 outputs differ: extra")

    def test_sandboxes_left_behind(self):
        self.fails("left", "sandboxes that were not deleted: 0 without the change, 2 with it")
        self.fails("left by base", "sandboxes that were not deleted: 2 without the change, 0 with it")

    def test_deletion_that_never_ends(self):
        clock = itertools.count(0, 100)
        with (mock.patch.object(run.time, "monotonic", lambda: next(clock)),
              self.assertRaisesRegex(run.Invalid, "fix, synthetic, after the measured build: the trash was not")):
            self.drive("stuck")

    def test_changed_source(self):
        self.fails("source", "builds changed sources: fix: +http_archive+some-sys/generated.h")

    def test_invalid(self):
        for fault, reason in (("local", r"in the sandbox of hard links: \[0\]"),
                              ("copies", "copied instead of linked"),
                              ("unlinked", "expected a link")):
            with self.subTest(fault), self.assertRaisesRegex(run.Invalid, reason):
                self.drive(fault)

    def test_wall_time_may_stay_the_same_but_not_grow(self):
        def side(wall, create):
            return [{"wall_s": wall, "create_s": create, "delete_s": 0}] * 5
        base = side(100, 10)
        self.assertEqual([], run.judge(base, side(102, 5), [], [])[1])
        self.assertEqual(["the wall time grew by more than 3%"], run.judge(base, side(104, 5), [], [])[1])


if __name__ == "__main__":
    unittest.main()
