#!/usr/bin/env python3
"""Compares two Bazel binaries when there is enough memory: a Java build and many small actions.

usage: costs.py MASTER FIX JAVA_WORKSPACE OUT
"""
import pathlib
import re
import statistics
import subprocess
import sys
import time

ROUNDS = 5
ACTIONS = 10000
JAVA_TARGET = "//src/main/java/com/google/devtools/build/lib/worker/..."
RULE = """def _impl(ctx):
    outs = []
    for i in range(ctx.attr.count):
        out = ctx.actions.declare_file("%d.out" % i)
        ctx.actions.run_shell(outputs = [out], command = "> " + out.path)
        outs.append(out)
    return [DefaultInfo(files = depset(outs))]

many = rule(implementation = _impl, attrs = {"count": attr.int()})
"""


def main():
    master, fix, java, out = map(lambda p: pathlib.Path(p).resolve(), sys.argv[1:])
    many = out / "many"
    many.mkdir(parents=True)
    (many / "MODULE.bazel").touch()
    (many / "many.bzl").write_text(RULE)
    (many / "BUILD.bazel").write_text(
        f'load(":many.bzl", "many")\nmany(name = "many", count = {ACTIONS})\n')
    cases = {
        "java": (java, [JAVA_TARGET]),
        "many": (many, ["--spawn_strategy=local", "//:many"]),
    }
    binaries = {"master": master, "fix": fix}
    times = {(case, arm): [] for case in cases for arm in binaries}
    ended = dict.fromkeys(times, 0)

    for case, (workspace, args) in cases.items():
        def bazel(arm, *command):
            return subprocess.run(
                [binaries[arm], f"--output_base={out / (case + '-' + arm)}", *command],
                cwd=workspace, check=True, text=True, stdout=subprocess.PIPE).stdout.strip()

        build = ["build", "--curses=no", "--noshow_progress", "--show_result=0", *args]
        for number in range(ROUNDS + 1):
            for arm in list(binaries)[:: 1 if number % 2 == 0 else -1]:
                bazel(arm, "clean")
                start = time.monotonic()
                bazel(arm, *build)
                seconds = time.monotonic() - start
                # Round 0 downloads and warms up.
                if number:
                    times[case, arm].append(seconds)
                    print(case, arm, number, f"{seconds:.2f}", flush=True)
                log = pathlib.Path(bazel(arm, "info", "server_log")).read_text(errors="replace")
                ended[case, arm] += len(re.findall(r"Ended \d+ idle worker processes", log))
                bazel(arm, "shutdown")

    print("| Case | Arm | Median, s | Lowest, s | Highest, s | Times workers were ended |")
    print("|" + " --- |" * 6)
    for (case, arm), values in times.items():
        print(f"| {case} | {arm} | {statistics.median(values):.2f} | {min(values):.2f}"
              f" | {max(values):.2f} | {ended[case, arm]} |")
    extra = statistics.median(times["many", "fix"]) - statistics.median(times["many", "master"])
    print(f"\nDifference per small action: {extra / ACTIONS * 1e6:.0f} us")
    if any(ended.values()):
        sys.exit("workers were ended although there was enough memory")


if __name__ == "__main__":
    main()
