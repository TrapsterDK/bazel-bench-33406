"""Tests server-gc.py with made-up numbers and a fake Bazel. Needs no real Bazel."""
import contextlib
import importlib.util
import io
import os
import pathlib
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("bench", os.path.join(os.path.dirname(os.path.abspath(__file__)), "server-gc.py"))
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)

FAKE = r'''#!/usr/bin/python3 -I
import os, pathlib, re, signal, subprocess, sys, time
args = sys.argv[1:]
base = pathlib.Path(next(a.split("=", 1)[1] for a in args if a.startswith("--output_base=")))
pid = base / "server/server.pid.txt"
if args[-1] == "shutdown":
    if pid.exists():
        os.kill(int(pid.read_text()), signal.SIGKILL)
        pid.unlink()
    sys.exit(0)
if "@MODE@" == "crash" or "@MODE@" == "crash-serial" and "--host_jvm_args=-XX:+UseSerialGC" in args:
    print("made-up error")
    sys.exit(37)
pid.parent.mkdir(parents=True, exist_ok=True)
pid.write_text(str(subprocess.Popen(["sleep", "60"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).pid))
time.sleep(0.05)
values = int(re.search(r"values = (\d+)", pathlib.Path("gcload/lib0/BUILD.bazel").read_text())[1])
gc = next(a for a in args if "-Xlog:gc:file=" in a).split("file=")[1].split(":")[0]
text = "[1.0s] GC(0) Pause Young (Allocation Failure) 20M->3M(30M) 100.0ms\n"
if "--experimental_force_gc_before_discard_analysis_cache" in args:
    text += "[2.0s] GC(1) Pause Full (System.gc()) 2000M->%dM(3000M) 900.0ms\n" % (300 + 3 * values * (@ADDS@))
pathlib.Path(gc).write_text(text)
packages = len(list(pathlib.Path("gcload").glob("work*")))
print("INFO: 9,999 processes: 1 internal, %s local." % format(packages * 400 - (@MISSING@), ","))
'''


class Numbers(unittest.TestCase):
    def test_interval(self):
        self.assertIsNone(bench.median_interval(range(4)))
        self.assertEqual(bench.median_interval(range(8)), (1, 6))
        self.assertEqual(bench.median_interval(range(12)), (2, 9))

    def test_judge(self):
        low, high, even = [-20] * 8, [0] * 8, [0, 1] * 4
        for peak, end, wall, expected in (
            (low, high, even, "PASS"),
            (high, low, even, "PASS"),
            ([-15] * 8, high, [2] * 8, "PASS"),
            (low[:7] + [5], high, even, "PASS"),
            (low[:6] + [5, 5], high, even, "NO GAIN"),
            (low[:6] + [5, 5], [5, 5] + low[:6], even, "NO GAIN"),
            ([-14.9] * 8, high, even, "NO GAIN"),
            (low, high, [3] * 8, "TOO SLOW"),
            (low, high, [0, 0, 0, 0, 0, 0, 0, 9], "PASS"),
            (low, high, [0, 0, 0, 0, 0, 0, 9, 9], "UNCLEAR"),
            (low, high, [-6, 6] * 4, "UNCLEAR"),
            (low[:7], high[:7], even[:7], "UNCLEAR"),
            ([-20] * 11 + [0] * 2, [0] * 13, [0] * 13, "NO GAIN"),
            ([-20] * 12 + [0], [0] * 13, [0] * 13, "PASS"),
        ):
            with self.subTest(peak=peak, end=end, wall=wall):
                self.assertTrue(bench.judge(peak, end, wall).startswith(expected), bench.judge(peak, end, wall))

    def test_changes(self):
        rounds = [{"a": {"x": 100}, "b": {"x": 80}}, {"a": {"x": 100}}, {"a": {"x": 50}, "b": {"x": 55}}]
        for value, expected in zip(bench.changes(rounds, "a", "b", "x"), (-20, 10), strict=True):
            self.assertAlmostEqual(value, expected)

    def test_order(self):
        places = {name: [bench.order(n).index(name) for n in range(10)] for name in bench.VARIANTS}
        self.assertEqual({sum(p) for p in places.values()}, {20})

    def test_gc_log(self):
        text = """[0.5s] Using G1
[1.0s] GC(0) Pause Young (Normal) (G1 Evacuation Pause) 24M->3M(256M) 2.500ms
[1.1s] GC(1) Concurrent Mark Cycle
[1.2s] GC(1) Pause Remark 30M->20M(256M) 1.500ms
[1.3s] GC(1) Pause Cleanup 20M->20M(256M) 1.000ms
[1.4s] GC(1) Concurrent Mark Cycle 55.000ms
[1.5s] GC(2) Pause Full (Ergonomics) 200M->100M(256M) 995.000ms
[1.6s] GC(3) Pause Full (System.gc()) 2938M->1265M(3000M) 700.000ms
"""
        gc, live = bench.parse_gc_log(text)
        self.assertEqual((round(gc["pause"], 6), gc["pauses"], gc["full"], live), (1.0, 4, 1, [1265]))

    def test_local_actions(self):
        self.assertEqual(bench.local_actions("INFO: 40,012 processes: 12 internal, 40,000 local.\n"), 40000)
        self.assertEqual(bench.local_actions("INFO: 5 processes: 5 internal.\n"), 0)
        self.assertEqual(bench.local_actions(""), 0)

    def test_server_cpu(self):
        total, gc = bench.server_cpu(os.getpid())
        self.assertGreater(total, 0)
        self.assertEqual(gc, 0)


class Runs(unittest.TestCase):
    def go(self, name="synthetic", mode="good", adds="1", missing="0", stop=1e12):
        with tempfile.TemporaryDirectory() as folder:
            work = pathlib.Path(folder)
            (work / "ws").mkdir()
            text = FAKE.replace("@MODE@", mode).replace("@ADDS@", adds).replace("@MISSING@", missing)
            (work / "bazel").write_text(text)
            (work / "bazel").chmod(0o755)
            saved = {k: getattr(bench, k) for k in ("INTERVAL", "IDLE_SECONDS", "MAX_ROUNDS", "LIB_PACKAGES", "server_cpu")}
            bench.INTERVAL, bench.IDLE_SECONDS, bench.MAX_ROUNDS, bench.LIB_PACKAGES = 0.01, 0, 8, 2
            bench.server_cpu = lambda pid: (10.0, 1.0)
            out = io.StringIO()
            try:
                with contextlib.redirect_stdout(out):
                    code = bench.main(name, folder, stop)
            finally:
                for key, value in saved.items():
                    setattr(bench, key, value)
            return code, out.getvalue()

    def test_good(self):
        for name in ("synthetic", "real"):
            with self.subTest(name):
                code, out = self.go(name)
                self.assertEqual(code, 0, out)
                self.assertIn("live-2: 1200 MB", out)
                self.assertEqual(out.count("RAW "), 1 + 3 + 4 + 8 * 5, out)
                self.assertEqual(out.count("VERDICT "), 4, out)
                self.assertEqual(out.count("COMPARE "), 4, out)
                self.assertIn("NO GAIN", out)

    def test_dropped(self):
        code, out = self.go(mode="crash-serial")
        self.assertEqual(code, 0, out)
        self.assertRegex(out, "VERDICT synthetic serial against parallel: FAILED: .*exit 37")
        self.assertRegex(out, "VERDICT synthetic g1 against parallel: NO GAIN")

    def test_bad_runs(self):
        for changed, expected in (
            ({"mode": "crash"}, "exit 37"),
            ({"adds": "0"}, "don't add live heap"),
            ({"missing": "1"}, "39999 local actions, 40000 expected"),
        ):
            with self.subTest(**changed):
                code, out = self.go(**changed)
                self.assertEqual(code, 1)
                self.assertRegex(out, f"VERDICT synthetic: FAILED, no result: .*{expected}")

    def test_short_of_time(self):
        code, out = self.go(stop=0)
        self.assertEqual(code, 0, out)
        self.assertIn("10000 actions", out)
        self.assertIn("UNCLEAR: 0 rounds", out)


if __name__ == "__main__":
    unittest.main()
