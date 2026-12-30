#!/usr/bin/env python3
"""Compares the worker pool sizes of two Bazel binaries with a warm server and cold workers.

java          java_library compiles, one worker request per process, default --jobs
java-16       the same, while Bazel is told that the machine has 16 CPUs
waiting       requests that wait 30 ms, use 2 ms of CPU and reserve nothing, with --jobs=64
"""

import argparse
import json
import os
import pathlib
import shutil
import statistics
import subprocess
import sys
import threading
import time

CPUS = os.cpu_count()
SINGLEPLEX = ["--noworker_multiplex"]
CASES = {
    "java": ("//java:all", SINGLEPLEX, CPUS),
    "java-16": ("//java:all", SINGLEPLEX + ["--jobs=16", "--local_resources=cpu=16"], 16),
    "waiting": ("//:waiting", ["--jobs=64"], 64),
}
CONFIGS = ["old default", "new default", "old max=CPUs", "old max=jobs"]


def workers(out):
    found = {}
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        try:
            command = pathlib.Path("/proc", entry, "cmdline").read_bytes().split(b"\0")
            if b"--persistent_worker" not in command:
                continue
            if not os.readlink(f"/proc/{entry}/cwd").startswith(f"{out}/"):
                continue
            rollup = pathlib.Path("/proc", entry, "smaps_rollup").read_text()
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            continue
        pss = [line for line in rollup.splitlines() if line.startswith("Pss:")]
        if pss:
            found[int(entry)] = int(pss[0].split()[1])
    return found


def used_memory_mb():
    fields = dict(line.split(":") for line in open("/proc/meminfo"))
    return (int(fields["MemTotal"].split()[0]) - int(fields["MemAvailable"].split()[0])) // 1024


class Sampler(threading.Thread):
    def __init__(self, out):
        super().__init__(daemon=True)
        self.out = out
        self.stopped = threading.Event()
        self.pids = set()
        self.peak_workers = self.peak_worker_kb = self.peak_used_mb = self.samples = 0

    def run(self):
        while not self.stopped.is_set():
            found = workers(self.out)
            self.pids |= found.keys()
            self.peak_workers = max(self.peak_workers, len(found))
            self.peak_worker_kb = max(self.peak_worker_kb, sum(found.values()))
            self.peak_used_mb = max(self.peak_used_mb, used_memory_mb())
            self.samples += 1
            self.stopped.wait(0.2)


class Bazel:
    def __init__(self, binary, workspace, out, name):
        self.command = [
            binary, "--ignore_all_rc_files", f"--output_user_root={out / 'root'}",
            f"--output_base={out / ('base-' + name)}",
        ]
        self.workspace = workspace
        self.out = out
        self.log = open(out / f"bazel-{name}.log", "a")

    def __call__(self, *args):
        self.log.write(f"\n$ {args}\n")
        self.log.flush()
        result = subprocess.run(
            self.command + list(args), cwd=self.workspace, stdout=self.log,
            stderr=subprocess.STDOUT, env={**os.environ, "USE_BAZEL_VERSION": ""})
        if result.returncode:
            sys.exit(f"exit {result.returncode}, last lines of {self.log.name}:\n"
                     + "\n".join(pathlib.Path(self.log.name).read_text().splitlines()[-60:]))


def write_java(workspace, targets):
    package = workspace / "java"
    package.mkdir()
    rules = ['load("@rules_java//java:java_library.bzl", "java_library")']
    for target in range(targets):
        for number in range(10):
            name = f"T{target}C{number}"
            methods = "\n".join(
                f"""  static Map<String, List<Integer>> group{m}(List<Integer> values) {{
    return values.stream().filter(v -> v % {m + 2} == {number % 2})
        .collect(Collectors.groupingBy(v -> "k" + (v % {m + 3}), Collectors.toList()));
  }}""" for m in range(20))
            (package / f"{name}.java").write_text(
                "package java_bench;\n\nimport java.util.List;\nimport java.util.Map;\n"
                f"import java.util.stream.Collectors;\n\nfinal class {name} {{\n{methods}\n}}\n")
        rules.append(f'java_library(name = "t{target}", srcs = glob(["T{target}C*.java"]))')
    (package / "BUILD.bazel").write_text("\n".join(rules) + "\n")


def measure(bazel, target, flags):
    flags = ["--color=no", "--curses=no", "--noshow_progress", "--show_result=0",
             "--java_runtime_version=remotejdk_21", *flags]
    bazel("clean")
    bazel("build", "--nobuild", *flags, target)
    leftover = workers(bazel.out)
    if leftover:
        sys.exit(f"workers of another build are running: {sorted(leftover)}")
    load = os.getloadavg()[0]
    sampler = Sampler(bazel.out)
    sampler.start()
    start = time.monotonic()
    bazel("build", *flags, target)
    wall = time.monotonic() - start
    sampler.stopped.set()
    sampler.join()
    bazel("clean")
    return {
        "wall_s": round(wall, 2), "peak_workers": sampler.peak_workers,
        "started_workers": len(sampler.pids), "peak_worker_mb": sampler.peak_worker_kb // 1024,
        "peak_used_mb": sampler.peak_used_mb, "load_before": round(load, 1),
        "load_after": round(os.getloadavg()[0], 1), "samples": sampler.samples,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("old")
    parser.add_argument("new")
    parser.add_argument("project", type=pathlib.Path)
    parser.add_argument("out", type=pathlib.Path)
    parser.add_argument("--runs", type=int, default=6)
    parser.add_argument("--java-targets", type=int, default=160)
    parser.add_argument("--waiting-requests", type=int, default=4000)
    parser.add_argument("--cases", default=",".join(CASES))
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True)
    workspace = out / "workspace"
    shutil.copytree(args.project, workspace)
    (workspace / "BUILD.bazel").write_text(
        'load(":bench.bzl", "waiting")\n\nexports_files(["worker.py"])\n\n'
        f'waiting(name = "waiting", count = {args.waiting_requests})\n')
    write_java(workspace, args.java_targets)

    print(f"{CPUS} CPUs, load {os.getloadavg()}, {used_memory_mb()} MB in use before the start",
          flush=True)
    old = Bazel(os.path.abspath(args.old), workspace, out, "old")
    new = Bazel(os.path.abspath(args.new), workspace, out, "new")
    cases = args.cases.split(",")
    results = {}
    try:
        for bazel in (old, new):
            for case in cases:
                target, flags, _ = CASES[case]
                measure(bazel, target, flags)
        with open(out / "results.jsonl", "w") as raw:
            for run in range(args.runs):
                for case in cases:
                    target, flags, jobs = CASES[case]
                    limits = {
                        "old default": [], "new default": [],
                        "old max=CPUs": ["--worker_max_instances=HOST_CPUS"],
                        "old max=jobs": [f"--worker_max_instances={jobs}"],
                    }
                    configs = CONFIGS if jobs != CPUS else CONFIGS[:-1]
                    for config in configs if run % 2 == 0 else reversed(configs):
                        bazel = new if config.startswith("new") else old
                        result = measure(bazel, target, flags + limits[config])
                        results.setdefault((case, config), []).append(result)
                        line = json.dumps({"run": run + 1, "case": case, "config": config, **result})
                        raw.write(line + "\n")
                        raw.flush()
                        print(line, flush=True)
    finally:
        for bazel in (old, new):
            subprocess.run(bazel.command + ["shutdown"], cwd=workspace)

    print(f"\n{args.runs} runs each, {CPUS} CPUs, load {os.getloadavg()}")
    print("\n| Case | Configuration | Wall time, median (range) | Peak workers"
          " | Peak worker memory | Peak memory in use |\n| --- | --- | --- | --- | --- | --- |")
    for case in cases:
        for config in CONFIGS:
            if (case, config) not in results:
                continue
            values = {key: [r[key] for r in results[case, config]] for key in result}
            walls = values["wall_s"]
            peaks = values["peak_workers"]
            print(f"| {case} | {config} | {statistics.median(walls):.1f} s"
                  f" ({min(walls):.1f} to {max(walls):.1f}) | {min(peaks)} to {max(peaks)}"
                  f" | {statistics.median(values['peak_worker_mb']):.0f} MB"
                  f" | {statistics.median(values['peak_used_mb']):.0f} MB |")


if __name__ == "__main__":
    main()
