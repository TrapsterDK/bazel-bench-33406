"""Tests worker-staging-bench.py with made-up numbers and a fake Bazel. Needs no real Bazel."""
import contextlib
import copy
import importlib.util
import io
import json
import math
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
spec = importlib.util.spec_from_file_location("bench", os.path.join(HERE, "worker-staging-bench.py"))
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)

FAKE = r'''#!/usr/bin/python3 -I
import gzip, json, os, pathlib, re, sys
args = sys.argv[1:]
side, mode = pathlib.Path(sys.argv[0]).name.split("-")
base = pathlib.Path(next(a.split("=", 1)[1] for a in args if a.startswith("--output_base=")))
if args[-1] == "shutdown":
    sys.exit(0)
if args[-2:] == ["info", "server_pid"]:
    print(os.getppid())
    sys.exit(0)
if args[-2:] == ["info", "bazel-bin"]:
    print(base / "bin")
    sys.exit(0)
case, target = re.match(r"//(case\d+):(\w+)", next(a for a in args if a.startswith("//"))).groups()
actions = int(re.search(r"count = (\d+)", pathlib.Path(case, "BUILD.bazel").read_text())[1])
builds = base / "builds"
base.mkdir(parents=True, exist_ok=True)
number = int(builds.read_text()) if builds.exists() else 0
builds.write_text(str(number + 1))
if mode == "crash" and number == 20:
    sys.exit("made-up crash")
tracked = side == "fix"
for a in args:
    if a.startswith("--experimental_worker_sandbox_inmemory_tracking=") and mode != "ignored":
        tracked = not a.endswith("=false")
if target == "check":
    out = base / "bin" / case / "check/out"
    out.mkdir(parents=True, exist_ok=True)
    for i in range(actions):
        (out / str(i)).write_text('["stale: x"]' if mode == "stale" and i == 3 else "[]")
spans = actions - (mode == "missing" and number == 20)
time = 1000 if tracked != (mode == "slow") else 6000
events = [{"name": "workerExecRoot.createFileSystem", "dur": time + i + number} for i in range(spans)]
if "--record_full_profiler_data" in args:
    events += [{"name": "/x/bazel-workers/y", "cat": "VFS readlink"}] * (actions * (1 if tracked else 100))
profile = next(a.split("=", 1)[1] for a in args if a.startswith("--profile="))
with gzip.open(profile, "wt") as f:
    f.write("[\n" + ",\n".join(map(json.dumps, events)) + "\n]\n")
'''


def numbers():
    """A clear gain: every value falls from 10 to 5."""
    def one(pair, side):
        second = (side == "fix") == (pair % 2 == 0)
        return {"started": 1 + 2 * pair + second, **dict.fromkeys(bench.LABELS, 10.0 if side == "base" else 5.0)}
    results = {case: {side: [one(pair, side) for pair in range(10)] for side in ("base", "fix")}
               for case in bench.CASES}
    return results, {case: {"base": [], "fix": []} for case in bench.CASES}


class Verdict(unittest.TestCase):
    def setUp(self):
        self.results, self.wrong = numbers()

    def reasons(self):
        with contextlib.redirect_stdout(io.StringIO()) as printed:
            reasons = bench.verdict(self.results, self.wrong)
        self.assertEqual(printed.getvalue().count("CONDITION "), 4)
        return [reason.split(":")[0][-1] for reason in reasons]

    def set_fix(self, case, values):
        for run, value in zip(self.results[case]["fix"], values, strict=True):
            run["prepare_ms"] = value

    def test_clear_gain(self):
        self.assertEqual(self.reasons(), [])

    def test_clear_loss(self):
        for case in bench.CASES:
            self.set_fix(case, [20.0] * 10)
        self.assertEqual(self.reasons(), ["2", "3", "4"])

    def test_wrong_input_drops(self):
        self.wrong[bench.PLAN]["fix"] = ["request 3: stale: x"]
        self.assertEqual(self.reasons(), ["1"])

    def test_shared_needs_nine_lower_pairs(self):
        self.set_fix(bench.SHARED, [5.0] * 9 + [11.0])
        self.assertEqual(self.reasons(), [])
        self.set_fix(bench.SHARED, [5.0] * 8 + [10.0, 11.0])
        self.assertEqual(self.reasons(), ["2"])

    def test_lint_drops_at_eight_slower_pairs(self):
        self.set_fix(bench.LINT, [11.0] * 7 + [10.0, 5.0, 5.0])
        self.assertEqual(self.reasons(), [])
        self.set_fix(bench.LINT, [11.0] * 8 + [5.0, 5.0])
        self.assertEqual(self.reasons(), ["3"])

    def test_one_directory_drops_above_ten_percent(self):
        self.set_fix(bench.ONE_DIRECTORY, [11.0] * 10)
        self.assertEqual(self.reasons(), [])
        self.set_fix(bench.ONE_DIRECTORY, [11.01] * 10)
        self.assertEqual(self.reasons(), ["4"])

    def test_no_verdict_without_complete_data(self):
        def broken(change):
            results, wrong = copy.deepcopy((self.results, self.wrong))
            change(results, wrong)
            with self.assertRaises(bench.NoVerdict):
                bench.verdict(results, wrong)
        for case in bench.CASES:
            broken(lambda results, wrong: results.pop(case))
            broken(lambda results, wrong: wrong.pop(case))
            for side in ("base", "fix"):
                broken(lambda results, wrong: results[case].pop(side))
                broken(lambda results, wrong: results[case][side].pop())
                broken(lambda results, wrong: wrong[case].pop(side))
                for key in ("started", *bench.LABELS):
                    broken(lambda results, wrong: results[case][side][4].pop(key))
                    for value in (None, 0, math.nan, math.inf):
                        broken(lambda results, wrong: results[case][side][4].update({key: value}))

        def same_order(results, wrong):
            for pair, run in enumerate(results[bench.LINT]["base"]):
                run["started"] = 1 + 2 * pair
            for pair, run in enumerate(results[bench.LINT]["fix"]):
                run["started"] = 2 + 2 * pair
        broken(same_order)
        broken(lambda results, wrong: wrong[bench.PLAN].update(base=["x"], fix=["x"]))


class Numbers(unittest.TestCase):
    def test_p99(self):
        self.assertEqual(bench.p99(range(1, 1001)), 990)
        self.assertEqual(bench.p99(range(1, 401)), 396)


class Worker(unittest.TestCase):
    def test_finds_wrong_inputs(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            (root / "worker.py").write_text(bench.WORKER)
            for path in ("case0/shared/d0/f0", "case0/shared/d0/f1", "case0/own/a0/d0/own-0", "case0/nonce"):
                bench.write(root / "source" / path, path)
                bench.write(root / "sandbox" / path, "")
                (root / "sandbox" / path).unlink()
                (root / "sandbox" / path).symlink_to(root / "source" / path)
            right = ["case0/shared/d0/f0", "case0/shared/d0/f1", "case0/own/a0/d0/own-0", "case0/nonce"]

            def seen(inputs):
                request = json.dumps({"arguments": [str(root / "out")], "inputs": [{"path": p} for p in inputs]})
                subprocess.run([sys.executable, "-I", root / "worker.py"], cwd=root / "sandbox", input=request + "\n",
                               text=True, check=True, env={"CHECK": "1"}, stdout=subprocess.DEVNULL)
                return [problem.split(":")[0] for problem in json.loads((root / "out").read_text())]

            self.assertEqual(seen(right), [])
            self.assertEqual(seen(right[1:]), ["left over"])
            self.assertEqual(seen([*right, "case0/x"]), ["missing"])
            link = root / "sandbox/case0/shared/d0/f1"
            link.unlink()
            link.symlink_to(root / "source/case0/shared/d0/f0")
            self.assertEqual(seen(right), ["stale"])
            link.unlink()
            link.symlink_to("nowhere")
            self.assertEqual(seen(right), ["unreadable"])


class WholeRun(unittest.TestCase):
    def outcome(self, mode):
        small = {name: case._replace(actions=20, shared=min(case.shared, 5), directories=1)
                 for name, case in bench.CASES.items()}
        with tempfile.TemporaryDirectory() as directory, mock.patch.object(bench, "CASES", small):
            binaries = [pathlib.Path(directory, f"{side}-{mode}") for side in ("base", "fix")]
            for binary in binaries:
                binary.write_text(FAKE)
                binary.chmod(0o755)
            argv = ["bench", *map(str, binaries), directory + "/out"]
            with mock.patch.object(sys, "argv", argv), mock.patch.object(
                    bench.pairs.Bazel, "cpu_seconds", mock.Mock(side_effect=range(1, 10**6))), \
                    contextlib.redirect_stdout(io.StringIO()) as printed:
                try:
                    bench.main()
                except SystemExit as e:
                    self.assertNotIn("VERDICT", printed.getvalue())
                    return f"failed: {e}"
        return printed.getvalue().splitlines()[-1]

    def test_gain(self):
        self.assertEqual(self.outcome("gain"), "VERDICT PASS")

    def test_loss(self):
        self.assertRegex(self.outcome("slow"), "^VERDICT DROP condition 2: .*condition 3: .*condition 4: ")

    def test_missing_measurement(self):
        self.assertIn("NO VERDICT: 19 prepared sandboxes for 20 actions", self.outcome("missing"))

    def test_crash(self):
        self.assertIn("made-up crash", self.outcome("crash"))

    def test_wrong_inputs_on_both_sides(self):
        self.assertIn("NO VERDICT: base has wrong inputs", self.outcome("stale"))

    def test_flag_without_effect(self):
        self.assertIn("NO VERDICT: VFS readlink", self.outcome("ignored"))


if __name__ == "__main__":
    unittest.main()
