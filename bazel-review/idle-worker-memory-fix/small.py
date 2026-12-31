#!/usr/bin/env python3
"""Measures what Bazel itself spends on a small local action, for three binaries.

usage: small.py measure BINARIES OUT RUNNER   BINARIES has master, 34078 and fix
       small.py summary ROUNDS.json...
"""
import itertools
import json
import math
import os
import pathlib
import re
import statistics
import subprocess
import sys
import time

from costs import RULE, available_mb

ARMS = ["master", "34078", "fix"]
ACTIONS = 5000
BUILDS = 2
BUDGET_S = 20 * 60
COMMAND_TIMEOUT_S = 180
MIN_ROUNDS = 12
LIMIT_US = 20


def server_cpu(pid):
    """CPU seconds of the server, without its child processes."""
    fields = pathlib.Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def meminfo_read_us(reads=20000):
    start = time.perf_counter()
    for _ in range(reads):
        with open("/proc/meminfo", "rb", buffering=0) as file:
            while file.read(4096):
                pass
    return (time.perf_counter() - start) / reads * 1e6


def measure(binaries, out, runner):
    begin = time.monotonic()
    workspace = out / "workspace"
    workspace.mkdir(parents=True)
    (workspace / "MODULE.bazel").touch()
    (workspace / "many.bzl").write_text(RULE)
    (workspace / "BUILD.bazel").write_text(
        f'load(":many.bzl", "many")\nmany(name = "many", count = {ACTIONS})\n')
    print(f"one read of /proc/meminfo: {meminfo_read_us():.1f} us", flush=True)

    def bazel(arm, *args):
        done = subprocess.run([binaries / arm, f"--output_base={out / arm}", *args],
                              cwd=workspace, text=True, timeout=COMMAND_TIMEOUT_S,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if done.returncode:
            sys.exit(f"{arm} {args[0]} failed with {done.returncode}:\n{done.stderr[-5000:]}")
        return done

    def build(arm):
        bazel(arm, "clean")
        pid = bazel(arm, "info", "server_pid").stdout.strip()
        cpu, start = server_cpu(pid), time.monotonic()
        log = bazel(arm, "build", "--curses=no", "--noshow_progress",
                    "--spawn_strategy=local", "//:many").stderr
        wall = time.monotonic() - start
        cpu = server_cpu(pid) - cpu
        if not re.search(rf"processes: .*\b{ACTIONS} local\b", log):
            sys.exit(f"{arm} didn't run its {ACTIONS} actions:\n{log[-5000:]}")
        if available_mb() < 2000:
            sys.exit("too little memory available")
        return cpu, wall

    def fresh_server(arm):
        # A new server each time, because servers of the same binary also differ in speed.
        build(arm)
        measured = [build(arm) for _ in range(BUILDS)]
        bazel(arm, "shutdown")
        return [sum(column) / BUILDS / ACTIONS * 1e6 for column in zip(*measured)]

    for arm in ARMS:
        build(arm)
        bazel(arm, "shutdown")
    orders = list(itertools.permutations(ARMS))
    rounds, longest = [], 0
    while time.monotonic() - begin + 1.2 * longest < BUDGET_S:
        start = time.monotonic()
        rounds.append({arm: fresh_server(arm) for arm in orders[(len(rounds) + runner) % 6]})
        longest = max(longest, time.monotonic() - start)
        print(len(rounds), json.dumps(rounds[-1]), flush=True)
        (out / "rounds.json").write_text(json.dumps(rounds))


def median_interval(values):
    """The median and its 95% confidence interval, for any distribution."""
    values, n = sorted(values), len(values)
    outside, skip = 0, 0
    while (outside := outside + math.comb(n, skip) / 2**n) <= 0.025:
        skip += 1
    return statistics.median(values), values[skip - 1], values[n - skip]


def summary(files):
    rounds = [r for file in files for r in json.loads(pathlib.Path(file).read_text())]
    print(f"{len(rounds)} rounds on {len(files)} runners, us per action\n")
    if len(rounds) < MIN_ROUNDS:
        sys.exit("too few rounds")
    print("| | Server CPU | Wall |\n| --- | --- | --- |")
    for arm in ARMS:
        cells = [f"{statistics.median(r[arm][i] for r in rounds):.1f}" for i in (0, 1)]
        print(f"| {arm}, median | {' | '.join(cells)} |")
    for base, arm in (("master", "34078"), ("34078", "fix"), ("master", "fix")):
        intervals = [median_interval([r[arm][i] - r[base][i] for r in rounds]) for i in (0, 1)]
        cells = [f"{m:+.1f} ({low:+.1f} to {high:+.1f})" for m, low, high in intervals]
        print(f"| {arm} - {base}, median of the rounds (95% interval) | {' | '.join(cells)} |")
        if (base, arm) == ("34078", "fix"):
            limited = intervals
    print()
    for name, (_, low, high) in zip(("Server CPU", "Wall"), limited):
        verdict = "within" if high <= LIMIT_US else "above" if low > LIMIT_US else "undecided for"
        print(f"{name}: {verdict} the limit of {LIMIT_US} us per action\n")
    if any(high > LIMIT_US for _, _, high in limited):
        sys.exit("not shown to be within the limit")


if __name__ == "__main__":
    if sys.argv[1] == "measure":
        measure(pathlib.Path(sys.argv[2]).resolve(), pathlib.Path(sys.argv[3]).resolve(),
                int(sys.argv[4]))
    else:
        summary(sys.argv[2:])
