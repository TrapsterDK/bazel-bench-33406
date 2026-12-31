"""What the benchmarks of single pull requests share."""

import argparse
import json
import pathlib
import re
import statistics
import sys
import time

import pairs

LABELS = {
    "wall_s": "wall time, s",
    "server_cpu_s": "server CPU, s",
    "program_cpu_s": "CPU of the programs it ran, s",
    "peak_rss_mb": "peak memory of the server, MB",
}


class Bazel(pairs.Bazel):
    def usage(self):
        process = pathlib.Path("/proc", self("info", "server_pid").stdout.strip())
        fields = (process / "stat").read_text().rsplit(")", 1)[1].split()
        user, system, child_user, child_system = (int(f) / pairs.TICKS for f in fields[11:15])
        peak = re.search(r"VmHWM:\s+(\d+) kB", (process / "status").read_text())[1]
        return {
            "server_cpu_s": round(user + system, 2),
            "program_cpu_s": round(child_user + child_system, 2),
            "peak_rss_mb": int(peak) // 1024,
        }

    def warm(self, *args):
        """Runs a command in the running server and returns its cost and what it printed."""
        before = self.usage()
        start = time.monotonic()
        log = self(*args).stderr
        wall = time.monotonic() - start
        after = self.usage()
        return {
            "wall_s": round(wall, 3),
            "server_cpu_s": round(after["server_cpu_s"] - before["server_cpu_s"], 2),
            "program_cpu_s": round(after["program_cpu_s"] - before["program_cpu_s"], 2),
        }, log

    def cold(self, *args):
        """Runs a command in a new server, whose start counts too."""
        self("shutdown")
        start = time.monotonic()
        log = self(*args).stderr
        wall = time.monotonic() - start
        return {"wall_s": round(wall, 3), **self.usage()}, log


class Benchmark:
    def __init__(self, description, pairs_per_case=10):
        parser = argparse.ArgumentParser(description=description)
        parser.add_argument("base")
        parser.add_argument("fix")
        parser.add_argument("out", type=pathlib.Path)
        parser.add_argument("--pairs", type=int, default=pairs_per_case)
        parser.add_argument("--smoke", action="store_true",
                            help="run small versions of all cases, and accept equal counts")
        args = parser.parse_args()
        self.smoke = args.smoke
        self.pairs = 1 if args.smoke else args.pairs
        self.out = args.out.resolve()
        self.workspace = self.out / "workspace"
        self.workspace.mkdir(parents=True)
        self.sides = [Bazel(name, binary, self.workspace, self.out)
                      for name, binary in (("base", args.base), ("fix", args.fix))]
        self.results = {}
        self.problems = []

    def size(self, full, small):
        return small if self.smoke else full

    def write(self, path, content):
        path = self.workspace / path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)

    def case(self, name, measure, differs=None, count=None):
        """Compares both sides. The count `differs` must be apart in every pair of runs.

        If a count costs time, `count` returns it from one more run per side.
        """
        runs = self.results[name] = pairs.run_pairs(name, self.sides, measure, self.pairs, 1)
        if count:
            for side in self.sides:
                extra = count(side)
                print(json.dumps({"case": name, "bazel": side.name, **extra}), flush=True)
                for run in runs[side.name]:
                    run.update(extra)
        if differs:
            base, fix = ([run[differs] for run in runs[side]] for side in ("base", "fix"))
            if min(base) <= max(fix) and min(fix) <= max(base):
                self.problems.append(f"{name}: {differs} is {base} before and {fix} after")

    def finish(self, counts, labels):
        for side in self.sides:
            side("shutdown")
        medians = {
            name: {side: {label: round(statistics.median(run[key] for run in runs))
                          for key, label in counts.items()}
                   for side, runs in sides.items()}
            for name, sides in self.results.items()}
        pairs.print_table(self.results, medians, labels)
        if self.problems and not self.smoke:
            sys.exit("the change was not reached: " + "; ".join(self.problems))
