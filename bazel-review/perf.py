"""What the benchmarks of single pull requests share."""

import argparse
import json
import os
import pathlib
import re
import statistics
import subprocess
import sys
import time

import pairs

LABELS = {
    "wall_s": "wall time, s",
    "server_cpu_s": "server CPU, s",
    "program_cpu_s": "CPU of the programs it ran, s",
    "peak_rss_mb": "peak memory of the server, MB",
}


def jdk_tool(name, *args):
    tool = pathlib.Path(os.environ["JAVA_HOME_21_X64"], "bin", name)
    return subprocess.run([tool, *map(str, args)], check=True, capture_output=True, text=True).stdout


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

    def analyze(self, *args):
        """Runs only the analysis of a command, after which test commands fail."""
        try:
            self(*args, "--nobuild")
        except SystemExit as error:
            if "Unable to run tests" not in str(error):
                raise

    def cold(self, *args):
        """Runs a command in a new server, whose start counts too."""
        self("shutdown")
        start = time.monotonic()
        log = self(*args).stderr
        wall = time.monotonic() - start
        return {"wall_s": round(wall, 3), **self.usage()}, log

    def collections(self):
        """Forces a collection and returns the MB before and after all collections so far."""
        self("info", "used-heap-size-after-gc")
        pid = self("info", "server_pid").stdout.strip()
        log = (self.output_base.parent / f"gc-{pid}.log").read_text()
        return [(int(before), int(after)) for before, after in
                re.findall(r"Pause .*?(\d+)M->(\d+)M\(", log)]

    def allocated_mb(self, collections):
        """Returns the memory allocated since collections() returned this."""
        now = self.collections()
        return sum(now[i][0] - now[i - 1][1] for i in range(len(collections), len(now)))

    def instances(self, name):
        """Counts the instances of a class in the heap, garbage included."""
        pid = self("info", "server_pid").stdout.strip()
        histogram = jdk_tool("jcmd", pid, "GC.class_histogram", "-all")
        return sum(int(line.split()[1]) for line in histogram.splitlines()
                   if len(line.split()) > 3 and line.split()[3].endswith(name))

    def samples(self, frames, *args):
        """Runs a command under the CPU profiler and counts the samples whose stack has all frames."""
        self(*args, "--experimental_command_profile=cpu")
        stacks = jdk_tool("jfr", "print", "--events", "jdk.ExecutionSample", "--stack-depth", 200,
                          self.output_base / "cpu.jfr").split("jdk.ExecutionSample {")[1:]
        if not stacks:
            raise SystemExit("the CPU profile has no samples")
        return {"samples": sum(all(frame in stack for frame in frames) for stack in stacks),
                "all_samples": len(stacks)}


class Benchmark:
    def __init__(self, description, pairs_per_case=10, gc_log=False):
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
        jvm_args = [f"-Xlog:gc:file={self.out}/gc-%p.log"] if gc_log else []
        self.sides = [Bazel(name, binary, self.workspace, self.out, jvm_args)
                      for name, binary in (("base", args.base), ("fix", args.fix))]
        self.results = {}
        self.problems = []

    def size(self, full, small):
        return small if self.smoke else full

    def write(self, path, content):
        path = self.workspace / path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content.encode())

    def write_java(self, path, calls=(), version=0):
        """Writes a class with ten methods, which use the given int expressions."""
        path = pathlib.PurePosixPath(path)
        sum_of_calls = "".join(f" + {call}" for call in calls)
        methods = "".join(f"""
  public static int value{i}() {{
    java.util.List<Integer> all = new java.util.ArrayList<>();
    for (int i = 0; i < {i + 2}; i++) {{
      all.add(i{sum_of_calls});
    }}
    return all.stream().mapToInt(value -> value * {version + 1}).sum();
  }}
""" for i in range(10))
        self.write(path, f"package {path.parent.name};\n\npublic final class {path.stem} {{{methods}}}\n")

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
