"""Tests genquery-scope.py with made-up numbers and a fake Bazel. Needs no real Bazel."""
import contextlib
import importlib.util
import io
import os
import pathlib
import sys
import tempfile
import time
import unittest

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("bench", os.path.join(os.path.dirname(os.path.abspath(__file__)), "genquery-scope.py"))
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)
bench.PACKAGES = 3

FAKE = r'''#!/usr/bin/python3 -I
import os, pathlib, sys, time
args = sys.argv[1:]
side = os.path.basename(sys.argv[0])
base = pathlib.Path(next(a.split("=", 1)[1] for a in args if a.startswith("--output_base=")))
run = base.parent.parent / "run"
if args[-1] == "shutdown":
    sys.exit(0)
if "@MODE@" == "crash":
    print("made-up error")
    sys.exit(37)
flag = "--heuristically_drop_nodes" in args
(base / "server").mkdir(parents=True, exist_ok=True)
(base / "server/server.pid.txt").write_text(side + ("+flag" if flag else ""))
text = side if "@MODE@" == "differs" else "same"
if "//top" in args:
    pathlib.Path("out-bin/top").mkdir(parents=True, exist_ok=True)
    pathlib.Path("out-bin/top/top.txt").write_text(text)
    (run / "mark").touch()
    while not (run / "go").exists():
        time.sleep(0.01)
elif "--output_groups=none" not in args:
    out = base / "execroot/_main/bazel-out/k8/bin/build/dist-tool-guards/distribution_build_scripts_paths"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(text)
'''
JCMD = r'''#!/usr/bin/python3 -I
import sys
before = sys.argv[1] == "before"
print("before:")
print(" num     #instances         #bytes  class name (module)")
print("   1:   10   500  [B (java.base@25)")
if before:
    print("   2:   1   24  com.google.devtools.build.lib.rules.genquery.GenQueryPackageProvider")
print("   3:   @PACKAGES@   24  com.google.devtools.build.lib.skyframe.PackageValue")
print("Total   11   %d" % (2000000 if before else 1000000))
'''


def rounds(change, noise, count):
    return [([10, 10], [10 * (1 + (change + noise * (-1) ** i) / 100)] * 2) for i in range(count)]


class Numbers(unittest.TestCase):
    def test_interval(self):
        self.assertIsNone(bench.median_interval(range(5)))
        self.assertEqual(bench.median_interval(range(6)), (0, 5))
        self.assertEqual(bench.median_interval(range(10)), (1, 8))
        self.assertEqual(bench.median_interval(range(20)), (5, 14))

    def test_verdict(self):
        for change, noise, count, heap, same, expected in (
            (0, 0.5, 20, 80, True, "PASS"),
            (1.9, 0, 20, 91.9, True, "PASS"),
            (0, 0.5, 20, 92.1, True, "NO GAIN"),
            (3, 0.5, 20, 80, True, "NO GAIN"),
            (0, 5, 20, 80, True, "UNCLEAR"),
            (0, 0, 5, 80, True, "UNCLEAR"),
            (0, 0.5, 20, 80, False, "FAIL"),
        ):
            with self.subTest(change=change, noise=noise, count=count, heap=heap):
                result = bench.verdict({"before": [100], "after": [heap]}, rounds(change, noise, count), same)
                self.assertTrue(result.startswith(expected), result)

    def test_precise(self):
        self.assertTrue(bench.precise(rounds(9, 0.5, 20)))
        self.assertFalse(bench.precise(rounds(0, 2, 20)))
        self.assertFalse(bench.precise(rounds(0, 0, 5)))

    def test_histogram(self):
        text = (" num     #instances         #bytes  class name (module)\n-----\n"
                "   1:          7           1000  [B (java.base@25)\n"
                f"   2:          2             48  {bench.SCOPE_CLASS}\n"
                f"   3:          3             72  {bench.PACKAGE_CLASS}\n"
                f"   4:          9             72  {bench.PACKAGE_CLASS}$Other\n"
                "Total            21           1192\n")
        self.assertEqual(bench.parse_histogram(text), (1192, 2, 3))
        with self.assertRaises(bench.Failed):
            bench.parse_histogram("")


class Runs(unittest.TestCase):
    def go(self, name, mode="good", packages=0, stop=1e12):
        with tempfile.TemporaryDirectory() as folder:
            work = pathlib.Path(folder)
            for path, text in (("bins/before", FAKE), ("bins/after", FAKE), ("jcmd", JCMD)):
                path = work / path
                path.parent.mkdir(exist_ok=True)
                path.write_text(text.replace("@MODE@", mode).replace("@PACKAGES@", str(packages)))
                path.chmod(0o755)
            (work / "ws").mkdir()
            old = bench.find_jcmd, bench.CASES, bench.precise
            bench.find_jcmd = lambda pid: str(work / "jcmd")
            bench.CASES = {name: bench.CASES[name]._replace(min_rounds=2, max_rounds=8, flag_rounds=2)}
            bench.precise = lambda rounds: len(rounds) == 6
            out = io.StringIO()
            try:
                with contextlib.redirect_stdout(out):
                    code = bench.main(name, folder, stop)
            finally:
                bench.find_jcmd, bench.CASES, bench.precise = old
            return code, out.getvalue()

    def test_both_cases(self):
        for name in ("synthetic", "real"):
            with self.subTest(name):
                code, out = self.go(name)
                self.assertEqual(out.count("RAW time"), 4 + 2 * 8 + 4 * 4, out)
                self.assertEqual(out.count("RAW heap"), 16 if name == "synthetic" else 4 + 2 * 4 + 2, out)
                self.assertIn("heap change: -50.0%", out)
                self.assertIn("heap change with --heuristically_drop_nodes (no limit): +0.0%", out)
                self.assertIn("output: same", out)
                self.assertRegex(out, f"VERDICT {name}: (PASS|UNCLEAR|NO GAIN)")
                self.assertEqual(code == 0, "PASS\n" in out)

    def test_bad_runs(self):
        for name in ("synthetic", "real"):
            for changed, expected in (
                ({"mode": "crash"}, "exit 37"),
                ({"mode": "differs"}, "FAIL: the genquery output differs"),
                ({"packages": 500}, "the discard didn't run"),
                ({"stop": 0}, "not enough runs"),
            ):
                with self.subTest(name=name, **changed):
                    if changed.get("packages") and name == "synthetic":
                        sleep, bench.time.sleep = time.sleep, lambda seconds: sleep(min(seconds, 0.01))
                        self.addCleanup(setattr, bench.time, "sleep", sleep)
                    code, out = self.go(name, **changed)
                    self.assertEqual(code, 1)
                    self.assertIn(expected, out)


if __name__ == "__main__":
    unittest.main()
