#!/usr/bin/env python3
"""Compares the build times of two Bazel binaries.

usage: costs.py enough|short MASTER FIX JAVA_WORKSPACE OUT

enough  a Java build and many small actions, with enough memory
short   the same Java build while another process holds most of the memory
"""
import pathlib
import re
import statistics
import subprocess
import sys
import threading
import time

ROUNDS = 5
ACTIONS = 10000
# Less than the 250 MB that an action declares by default.
LEFT_MB = 150
BUILD_TIMEOUT = 1200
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
HOLD = """import sys
held = b"x" * (int(sys.argv[1]) << 20)
print("ready", flush=True)
sys.stdin.read()
"""


def available_mb():
    text = pathlib.Path("/proc/meminfo").read_text()
    return int(re.search(r"^MemAvailable:\s+(\d+)", text, re.M).group(1)) // 1024


class Lowest:
    def __enter__(self):
        self.mb = available_mb()
        self.done = threading.Event()
        self.thread = threading.Thread(target=self.sample, daemon=True)
        self.thread.start()
        return self

    def sample(self):
        while not self.done.wait(0.1):
            self.mb = min(self.mb, available_mb())

    def __exit__(self, *_):
        self.done.set()
        self.thread.join()


class Held:
    """Memory held by another process."""

    def __init__(self, mb):
        self.mb = mb

    def __enter__(self):
        self.process = None
        if self.mb > 0:
            self.process = subprocess.Popen([sys.executable, "-c", HOLD, str(self.mb)],
                                            stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            if self.process.stdout.readline() != b"ready\n":
                sys.exit(f"could not hold {self.mb} MB")

    def __exit__(self, *_):
        if self.process:
            self.process.kill()
            self.process.wait()


def main():
    mode = sys.argv[1]
    master, fix, java, out = map(lambda p: pathlib.Path(p).resolve(), sys.argv[2:])
    out.mkdir(parents=True)
    cases = {"java": (java, [JAVA_TARGET])}
    if mode == "enough":
        many = out / "many"
        many.mkdir()
        (many / "MODULE.bazel").touch()
        (many / "many.bzl").write_text(RULE)
        (many / "BUILD.bazel").write_text(
            f'load(":many.bzl", "many")\nmany(name = "many", count = {ACTIONS})\n')
        cases["many"] = (many, ["--spawn_strategy=local", "//:many"])
    binaries = {"master": master, "fix": fix}
    results = {(case, arm): [] for case in cases for arm in binaries}

    for case, (workspace, args) in cases.items():
        def command(arm, *rest):
            return ["choom", "-n", "500", "--", binaries[arm],
                    f"--output_base={out / (case + '-' + arm)}", *rest]

        def bazel(arm, *rest):
            return subprocess.run(command(arm, *rest), cwd=workspace, check=True, text=True,
                                  stdout=subprocess.PIPE).stdout.strip()

        def build(arm, held_mb=0):
            bazel(arm, "clean")
            with Held(held_mb), Lowest() as lowest:
                start = time.monotonic()
                try:
                    code = subprocess.run(
                        command(arm, "build", "--curses=no", "--noshow_progress",
                                "--show_result=0", *args),
                        cwd=workspace, timeout=BUILD_TIMEOUT).returncode
                except subprocess.TimeoutExpired:
                    code = "timeout"
                seconds = time.monotonic() - start
            log = pathlib.Path(bazel(arm, "info", "server_log")).read_text(errors="replace")
            ended = sum(map(int, re.findall(r"Ended (\d+) idle worker processes", log)))
            bazel(arm, "shutdown")
            return {"exit": code, "seconds": seconds, "lowest_mb": lowest.mb, "ended": ended}

        # The first round downloads and warms up.
        for arm in binaries:
            if build(arm)["exit"]:
                sys.exit(f"{case} failed with enough memory, {arm}")
        held_mb = 0
        if mode == "short":
            held_mb = build("master")["lowest_mb"] - LEFT_MB
            print(f"held by another process: {held_mb} MB", flush=True)
            if held_mb <= 0:
                sys.exit("the build alone already uses up the memory")
        for number in range(1, ROUNDS + 1):
            for arm in list(binaries)[:: 1 if number % 2 == 0 else -1]:
                print("start", case, arm, number, flush=True)
                results[case, arm].append(build(arm, held_mb))
                print(case, arm, number, results[case, arm][-1], flush=True)

    print("| Case | Arm | Median, s | Lowest, s | Highest, s | Failed builds"
          " | Lowest available, MB | Ended workers per round |")
    print("|" + " --- |" * 8)
    median = {}
    for (case, arm), rounds in results.items():
        # A failed build stops early, so its time says nothing.
        times = [r["seconds"] for r in rounds if not r["exit"]]
        median[case, arm] = statistics.median(times) if times else None
        shown = (f"{median[case, arm]:.2f} | {min(times):.2f} | {max(times):.2f}" if times
                 else "- | - | -")
        print(f"| {case}, {mode} | {arm} | {shown} | {len(rounds) - len(times)} of {len(rounds)}"
              f" | {min(r['lowest_mb'] for r in rounds)}"
              f" | {', '.join(str(r['ended']) for r in rounds)} |")
    problems = []
    if mode == "enough":
        if median["many", "fix"] and median["many", "master"]:
            extra = median["many", "fix"] - median["many", "master"]
            print(f"\nDifference per small action: {extra / ACTIONS * 1e6:.0f} us")
        if any(r["ended"] for rounds in results.values() for r in rounds):
            problems.append("workers were ended although there was enough memory")
        if any(r["exit"] for rounds in results.values() for r in rounds):
            problems.append("a build failed although there was enough memory")
    else:
        if not any(r["ended"] for r in results["java", "fix"]):
            print("\nNo worker was ended, so this build didn't trigger the change.")
        failed = {arm: sum(r["exit"] != 0 for r in results["java", arm]) for arm in binaries}
        if failed["fix"] and not failed["master"]:
            problems.append("only the fix failed a build")
        if (median["java", "fix"] and median["java", "master"]
                and median["java", "fix"] > 1.05 * median["java", "master"]):
            problems.append("the fix is more than 5% slower")
    sys.exit("; ".join(problems) or None)


if __name__ == "__main__":
    main()
