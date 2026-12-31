"""Runs the same builds with two Bazel binaries in turn, each with its own warm server."""

import json
import os
import pathlib
import statistics
import subprocess
import sys
import time

TICKS = os.sysconf("SC_CLK_TCK") if hasattr(os, "sysconf") else None


class Bazel:
    def __init__(self, name, binary, workspace, out, jvm_args=()):
        self.name = name
        self.workspace = workspace
        self.output_base = out / f"base-{name}"
        self.command = [
            os.path.abspath(binary), "--ignore_all_rc_files", f"--output_user_root={out / 'root'}",
            f"--output_base={self.output_base}", "--host_jvm_args=-Xmx3g",
            *(f"--host_jvm_args={arg}" for arg in jvm_args),
        ]

    def __call__(self, *args):
        result = subprocess.run(
            self.command + list(args), cwd=self.workspace, capture_output=True, text=True,
            stdin=subprocess.DEVNULL, env={**os.environ, "USE_BAZEL_VERSION": ""})
        if result.returncode:
            sys.exit(f"{self.name} {args}: exit {result.returncode}\n{result.stderr[-5000:]}")
        return result

    def build(self, *args):
        """Returns what Bazel printed."""
        return self("build", "--color=no", "--curses=no", "--noshow_progress", "--show_result=0",
                    *args).stderr

    def cpu_seconds(self):
        pid = self("info", "server_pid").stdout.strip()
        fields = pathlib.Path("/proc", pid, "stat").read_text().rsplit(")", 1)[1].split()
        return (int(fields[11]) + int(fields[12])) / TICKS

    def timed(self, *builds):
        """Returns the time of the builds and the server CPU, and what the last build printed."""
        cpu = self.cpu_seconds()
        start = time.monotonic()
        for prepare, args in builds:
            prepare()
            log = self.build(*args)
        wall = time.monotonic() - start
        return {"wall_s": round(wall, 3), "server_cpu_s": round(self.cpu_seconds() - cpu, 2)}, log


def run_pairs(case, sides, measure, pairs, warm_up):
    """Calls measure(side) for both sides in turn and prints each result that is kept."""
    results = {side.name: [] for side in sides}
    for number in range(-warm_up, pairs):
        for side in sides if number % 2 == 0 else reversed(sides):
            result = measure(side)
            if number < 0:
                continue
            if hasattr(os, "getloadavg"):
                result["load"] = round(os.getloadavg()[0], 1)
            results[side.name].append(result)
            print(json.dumps({"case": case, "pair": number + 1, "bazel": side.name, **result}),
                  flush=True)
    return results


def print_table(results, counts, labels):
    print("\n| Case | | base | fix | fix lower in |\n| --- | --- | --- | --- | --- |")
    for case, sides in results.items():
        for key, count in counts[case]["base"].items():
            print(f"| {case} | {key} | {count:,} | {counts[case]['fix'][key]:,} | |")
        for key, label in labels.items():
            base, fix = ([run[key] for run in sides[name]] for name in ("base", "fix"))
            cells = [f"{statistics.median(v):.3f} ({min(v):.3f} to {max(v):.3f})" for v in (base, fix)]
            lower = sum(f < b for b, f in zip(base, fix))
            print(f"| {case} | {label} | {cells[0]} | {cells[1]} | {lower} of {len(base)} pairs |")
