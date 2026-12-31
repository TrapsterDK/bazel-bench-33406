"""Runs run.py against a stand-in for Bazel, to check what it measures and how it judges."""

import contextlib
import functools
import io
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
    (base / "server.log").write_text("x could not be hardlinked" if fault == "copies" else "")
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

    def test_slow(self):
        self.fails("slow", "the wall time improved by less than 3%")

    def test_output(self):
        self.fails("output", "1 outputs differ: stable")

    def test_extra_output(self):
        self.fails("extra", "1 outputs differ: extra")

    def test_changed_source(self):
        self.fails("source", "builds changed sources: fix: +http_archive+some-sys/generated.h")

    def test_invalid(self):
        for fault, reason in (("local", r"in the sandbox of hard links: \[0\]"),
                              ("copies", "copied instead of linked"),
                              ("unlinked", "expected a link")):
            with self.subTest(fault), self.assertRaisesRegex(run.Invalid, reason):
                self.drive(fault)

    def test_pairs_that_must_improve(self):
        def side(*walls):
            return [{"wall_s": wall, "create_s": wall, "delete_s": 0} for wall in walls]
        base = side(10, 10, 10, 10, 10)
        self.assertEqual([], run.judge(base, side(5, 5, 5, 5, 11), [], [])[1])
        self.assertEqual(["fewer than 4 pairs improved"],
                         run.judge(base, side(5, 5, 5, 11, 11), [], [])[1])


if __name__ == "__main__":
    unittest.main()
