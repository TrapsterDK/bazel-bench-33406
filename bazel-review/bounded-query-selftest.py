"""Tests bounded-query.py with made-up data and a fake Bazel. Needs no real Bazel."""
import contextlib
import importlib.util
import io
import os
import sys
import tempfile
import unittest

# No __pycache__ next to the script.
sys.dont_write_bytecode = True

spec = importlib.util.spec_from_file_location("bench", os.path.join(os.path.dirname(os.path.abspath(__file__)), "bounded-query.py"))
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)
# The repeats only matter for real measurements.
bench.CASES = [case._replace(repeat=min(case.repeat, 2)) for case in bench.CASES]

FAKE = r'''#!/usr/bin/python3 -I
import os, signal, subprocess, sys
mode = "@MODE@"
args = sys.argv[1:]
base = next(a.split("=", 1)[1] for a in args if a.startswith("--output_base="))
while args[0].startswith("--"):
    args.pop(0)
pidfile = base + ".pid"
def stop():
    if os.path.exists(pidfile):
        os.kill(int(open(pidfile).read()), signal.SIGTERM)
        os.remove(pidfile)
if args[0] in ("shutdown", "clean"):
    stop()
    sys.exit(0)
if not os.path.exists(pidfile):
    p = subprocess.Popen(["sleep", "60"], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    open(pidfile, "w").write(str(p.pid))
    open(base + ".gc.log", "w").write("[1s][info][gc] GC(0) Pause Young (Normal) 900M->10M(1000M) 1ms\n")
if args[0] == "info":
    print(open(pidfile).read() if args[1] == "server_pid" else "50MB")
    sys.exit(0)
open(base + ".gc.log", "a").write("[2s][info][gc] GC(1) Pause Young (Normal) 100M->10M(1000M) 1ms\n")
if mode == "crash":
    sys.exit(37)
count = 5 if mode == "short" else 2000
print("\n".join("//p%d" % i for i in range(count)))
if "//:top" in args[1]:
    print("ERROR: no such package 'missing' cycle detected no such target '//ok:none' boom syntax error in " + base, file=sys.stderr)
    if mode == "other":
        print("ERROR: another", file=sys.stderr)
    sys.exit(3 if "--keep_going" in args else 7)
'''


def made_up(before, after, pairs=10):
    make = lambda v: [dict.fromkeys(bench.METRICS, v + i / 1000) for i in range(pairs)]
    return {"before": make(before), "after": make(after)}


def cases(**changed):
    samples = {c.name: made_up(10, 10) for c in bench.CASES}
    samples.update({k.replace("_", " "): v for k, v in changed.items()})
    return samples


class Parsing(unittest.TestCase):
    def test_sizes(self):
        self.assertEqual(bench.parse_size("21MB\n"), 21)
        self.assertAlmostEqual(bench.parse_size("1024K"), 1.048576)
        with self.assertRaises(SystemExit):
            bench.parse_size("unknown")

    def test_heap(self):
        log = "[0.1s][info][gc] Using G1\n[1s][info][gc] GC(0) Pause Young (Normal) (G1 Evacuation Pause) 100M->8M(512M) 3.1ms\n" \
              "[2s][info][gc] GC(1) Concurrent Mark Cycle\n[3s][info][gc] GC(2) Pause Remark 200M->9M(512M) 1ms\n"
        self.assertEqual([round(v) for v in bench.heap_before_collections(log)], [105, 210])

    def test_errors(self):
        a = bench.normal_errors("Loading: 0 packages loaded\nERROR: b in /x/before\nERROR: a\n", "/x/before")
        b = bench.normal_errors("ERROR: a\nERROR: b in /x/after\n\n", "/x/after")
        self.assertEqual(a, b)
        self.assertEqual(len(a), 2)

    def test_cpu(self):
        stat = "12 (a) b) S " + " ".join(["0"] * 10) + " 150 50 0 0"
        self.assertEqual(bench.cpu_seconds(stat), 200 / os.sysconf("SC_CLK_TCK"))


class Summary(unittest.TestCase):
    def test_compare(self):
        c = bench.compare(made_up(10, 8), "wall s")
        self.assertEqual((c["won"], c["lost"], c["pairs"]), (10, 0, 10))
        self.assertAlmostEqual(c["change"], -20, places=1)
        self.assertIn("| 10 of 10 |", bench.table("cold", made_up(10, 8)))

    def test_order_alternates(self):
        self.assertEqual([bench.order(i)[0] for i in range(4)], ["before", "after"] * 2)

    def test_warm_order_is_even(self):
        first = [bench.warm_order(i)[0] for i in range(20)]
        # Each binary is first equally often, also within the even and the odd pairs.
        for pairs in (first, first[::2], first[1::2]):
            self.assertEqual(pairs.count("before"), pairs.count("after"))
        # And each one follows itself directly equally often.
        sides = [side for i in range(-1, 20) for side in bench.warm_order(i)]
        repeats = [a for a, b in zip(sides[1:], sides[2:]) if a == b]
        self.assertEqual(repeats.count("before"), repeats.count("after"))

    def test_verdicts(self):
        v = lambda samples, different=(), finished=True: bench.verdict(samples, list(different), finished)
        self.assertTrue(v(cases(cold=made_up(10, 8))).startswith("GAIN: cold wall"))
        self.assertTrue(v(cases()).startswith("NO PR: no clear"))
        self.assertTrue(v(cases(cold=made_up(10, 9.5))).startswith("NO PR: no clear"))
        self.assertTrue(v(cases(cold=made_up(10, 8, 9))).startswith("NO PR: no clear"))
        # The generated repos alone are no reason for a change.
        self.assertTrue(v(cases(**{"40 repos of 0.3 s": made_up(10, 1)})).startswith("NO PR: no clear"))
        self.assertTrue(v(cases(cold=made_up(10, 8), warm=made_up(10, 10.6))).startswith("NO PR as it is"))
        # No case may get worse, the generated ones included.
        for case in bench.CASES:
            self.assertTrue(v(cases(**{"fresh output base": made_up(10, 8), "cold": made_up(10, 8), case.name: made_up(10, 11.1)})).startswith("NO PR as it is"), case.name)
        self.assertTrue(v(cases(cold=made_up(10, 8)), ["warm"]).startswith("NO PR: different"))
        self.assertTrue(v(cases(cold=made_up(10, 8)), finished=False).startswith("INCOMPLETE"))
        self.assertTrue(v({}).startswith("INCOMPLETE"))

    def test_eight_of_ten_pairs_are_not_enough(self):
        samples = made_up(10, 8)
        for i in (0, 1):
            samples["after"][i] = dict.fromkeys(bench.METRICS, 11)
        self.assertTrue(bench.verdict(cases(cold=samples), [], True).startswith("NO PR: no clear"))

    def test_same_results(self):
        self.assertTrue(bench.same_results({1, 2}, {1}))
        self.assertFalse(bench.same_results({1}, {1, 2}))


class WholeRun(unittest.TestCase):
    def run_with(self, before, after):
        with tempfile.TemporaryDirectory() as d:
            for side, mode in (("before", before), ("after", after)):
                with open(d + "/" + side, "w") as f:
                    f.write(FAKE.replace("@MODE@", mode))
                os.chmod(d + "/" + side, 0o755)
            os.mkdir(d + "/src")
            out, code = io.StringIO(), None
            with contextlib.redirect_stdout(out):
                try:
                    code = bench.main(["bench.py", d + "/before", d + "/after", d + "/src", d + "/work", d + "/cache", "2"])
                except SystemExit as e:
                    code = e.code
            return code, out.getvalue()

    def setUp(self):
        self.summary = os.environ.pop("GITHUB_STEP_SUMMARY", None)

    def tearDown(self):
        if self.summary:
            os.environ["GITHUB_STEP_SUMMARY"] = self.summary

    def test_same(self):
        code, out = self.run_with("ok", "ok")
        self.assertEqual(code, 0, out)
        self.assertIn("VERDICT NO PR: no clear gain", out)
        # 100M of the query, not 900M from before it.
        self.assertIn("| cold | peak heap MB | 104.858 (104.858 to 104.858)", out)

    def test_different_errors(self):
        code, out = self.run_with("ok", "other")
        self.assertEqual(code, 1)
        self.assertIn("VERDICT NO PR: different results in errors, keep going", out)
        self.assertIn("ERROR: another", out)

    def test_failures_are_loud(self):
        for modes in (("crash", "ok"), ("ok", "crash"), ("ok", "short")):
            code, out = self.run_with(*modes)
            self.assertIn("BENCHMARK FAILED: ", str(code))
            self.assertIn("VERDICT INCOMPLETE", out)


if __name__ == "__main__":
    unittest.main()
