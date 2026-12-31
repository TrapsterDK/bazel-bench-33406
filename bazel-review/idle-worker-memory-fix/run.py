#!/usr/bin/env python3
"""Compares two Bazel binaries when a large action starts next to idle persistent workers.

Each cell starts a new Bazel server and does the same work:
warm      one request to each of 4 mnemonics, which leaves 4 idle workers holding memory
large     one sandboxed action that declares and touches --action-mb
requests  20 short requests to each mnemonic

No worker is ended by this script before the large action has finished.
A worker burns 2 s of CPU when it starts, in place of the startup of a real tool.
"""

import argparse
import ctypes
import json
import os
import pathlib
import re
import resource
import shutil
import signal
import subprocess
import sys
import threading
import time

MNEMONICS = [f"Idle{i}" for i in range(4)]
PASSES = 8
STARTUP_MS = 2000


def available_mb():
    with open("/proc/meminfo") as f:
        for line in f:
            if line.startswith("MemAvailable:"):
                return int(line.split()[1]) // 1024


def oom_kills():
    with open("/proc/vmstat") as f:
        return next(int(line.split()[1]) for line in f if line.startswith("oom_kill "))


def oom_victims(since):
    log = subprocess.run(["dmesg"], capture_output=True, text=True)
    if log.returncode:
        return None
    found = re.findall(r"^\[ *([\d.]+)\].*Killed process \d+ \((.+?)\) total-vm", log.stdout, re.M)
    return [name for when, name in found if float(when) >= since]


def memory_stall_seconds():
    try:
        text = pathlib.Path("/proc/pressure/memory").read_text()
    except OSError:
        return None
    return int(re.search(r"^full .*total=(\d+)", text, re.M).group(1)) / 1e6


def processes(folder):
    found = {}
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        try:
            if os.readlink(f"/proc/{entry}/cwd").startswith(f"{folder}/"):
                found[int(entry)] = pathlib.Path("/proc", entry, "cmdline").read_bytes().split(b"\0")
        except (FileNotFoundError, ProcessLookupError, PermissionError):
            continue
    return found


def workers(folder):
    return [pid for pid, command in processes(folder).items() if b"--persistent_worker" in command]


def resident_mb(pids):
    total = 0
    for pid in pids:
        try:
            status = pathlib.Path(f"/proc/{pid}/status").read_text()
        except (FileNotFoundError, ProcessLookupError):
            continue
        rss = re.search(r"^VmRSS:\s+(\d+)", status, re.M)
        total += int(rss.group(1)) if rss else 0
    return total // 1024


def kill(find):
    deadline = time.monotonic() + 30
    while pids := find():
        if time.monotonic() > deadline:
            sys.exit(f"still running after SIGKILL: {pids}")
        for pid in pids:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        time.sleep(0.05)


class Sampler(threading.Thread):
    def __init__(self):
        super().__init__(daemon=True)
        self.samples = []

    def run(self):
        while True:
            self.samples.append((time.monotonic(), available_mb()))
            time.sleep(0.1)

    def lowest(self, start, end):
        return min((mb for when, mb in self.samples if start <= when <= end), default=None)

    def largest_gap_ms(self, start, end):
        times = [start, *(when for when, _ in self.samples if start <= when <= end), end]
        return round(max(b - a for a, b in zip(times, times[1:])) * 1000)


class Bazel:
    def __init__(self, binary, project, out, phase_timeout):
        self.binary = os.path.abspath(binary)
        self.project = project
        self.phase_timeout = phase_timeout
        self.out = out
        self.base = out / "base"
        self.workspace = out / "workspace"
        self.log = out / "bazel.log"

    def prepare(self, workers_mb, action_mb):
        shutil.rmtree(self.workspace, ignore_errors=True)
        shutil.copytree(self.project, self.workspace)
        rules = ['load(":defs.bzl", "large_action", "worker_requests")',
                 'exports_files(["large.py", "worker.py"])',
                 f'large_action(name = "large", passes = {PASSES})']
        rules += [f'worker_requests(name = "{name}", count = {count}, memory_mb = '
                  f'{workers_mb // len(MNEMONICS)}, mnemonics = {json.dumps(MNEMONICS)}, '
                  f'startup_ms = {STARTUP_MS})' for name, count in (("warm", 1), ("requests", 20))]
        (self.workspace / "sizes.bzl").write_text(f"LARGE_MB = {action_mb}\n")
        (self.workspace / "BUILD.bazel").write_text("\n\n".join(rules) + "\n")
        self.log.write_text("")

    def __call__(self, *args):
        command = ["choom", "-n", "500", "--", self.binary, "--ignore_all_rc_files",
                   f"--output_user_root={self.out / 'root'}", f"--output_base={self.base}", *args]
        with open(self.log, "a") as log:
            print(f"\n$ {args}", file=log, flush=True)
            process = subprocess.Popen(command, cwd=self.workspace, stdout=log,
                                       stderr=subprocess.STDOUT)
            try:
                return process.wait(self.phase_timeout)
            except subprocess.TimeoutExpired:
                self.kill()
                process.wait()
                return "timeout"

    def build(self, target):
        return self("build", "--color=no", "--curses=no", "--noshow_progress", "--show_result=0",
                    "--lockfile_mode=off", "--local_resources=memory=8192",
                    "--strategy=Large=sandboxed", "--worker_max_instances=1", "--worker_verbose",
                    *(f"--strategy={m}=worker" for m in MNEMONICS), f"//:{target}")

    def kill(self):
        kill(lambda: list(processes(self.out)))

    def finish(self):
        self("shutdown")
        self.kill()
        if self.base.exists():
            subprocess.run(["chmod", "-R", "u+w", self.base], check=True)
            shutil.rmtree(self.base)


def cell(bazel, sampler, arm, workers_mb, action_mb):
    bazel.prepare(workers_mb, action_mb)
    result = {"arm": arm, "workers_mb": workers_mb, "action_mb": action_mb,
              "available_at_start_mb": available_mb()}
    kills, stall, since = oom_kills(), memory_stall_seconds(), time.monotonic()

    def phase(name, work):
        start = time.monotonic()
        code = work()
        end = time.monotonic()
        result[name] = {"exit": code, "wall_s": round(end - start, 2),
                        "lowest_mb": sampler.lowest(start, end),
                        "largest_gap_ms": sampler.largest_gap_ms(start, end)}

    phase("warm", lambda: bazel.build("warm"))
    idle = workers(bazel.out)
    result["idle_workers"], result["idle_workers_mb"] = len(idle), resident_mb(idle)
    result["available_before_large_mb"] = available_mb()
    print("before large " + json.dumps(result), flush=True)
    phase("large", lambda: bazel.build("large"))
    result["workers_after_large"] = len(workers(bazel.out))
    phase("requests", lambda: bazel.build("requests"))
    result["oom_kills"] = oom_kills() - kills
    result["oom_victims"] = oom_victims(since)
    result["memory_stall_s"] = stall if stall is None else round(memory_stall_seconds() - stall, 2)
    log = bazel.log.read_text()
    started = len(re.findall(r"Created new .* worker \(id", log))
    result["restarted_workers"] = started - result["idle_workers"]
    result["ran"] = re.findall(r"INFO: \d+ process(?:es)?: (.*)\.", log)
    bazel.finish()
    if any(result[name]["exit"] for name in ("warm", "large", "requests")):
        print("\n".join(log.splitlines()[-40:]), flush=True)
    return result


def measure(args):
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    unlimited = resource.RLIM_INFINITY
    if resource.getrlimit(resource.RLIMIT_MEMLOCK) == (unlimited, unlimited):
        MCL_CURRENT, MCL_FUTURE = 1, 2
        locked = ctypes.CDLL(None).mlockall(MCL_CURRENT | MCL_FUTURE) == 0
        print(f"sampler locked in memory: {locked}", flush=True)
    sampler = Sampler()
    sampler.start()
    bazel = Bazel(args.bazel, pathlib.Path(__file__).resolve().parent / "project", out,
                  args.phase_timeout)
    trial = cell(bazel, sampler, args.arm, 40, 40)
    print("trial " + json.dumps(trial), flush=True)
    if any(trial[name]["exit"] for name in ("warm", "large", "requests")):
        sys.exit("the trial at 40 MB failed")
    for number in range(args.rounds):
        result = {"round": number + 1,
                  **cell(bazel, sampler, args.arm, args.workers_mb, args.action_mb)}
        line = json.dumps(result)
        with open(out / "results.jsonl", "a") as f:
            f.write(line + "\n")
        print(line, flush=True)


def table(args):
    path = args.out / "results.jsonl"
    results = [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []
    results.sort(key=lambda r: (r["workers_mb"], r["arm"], r["round"]))
    lines = [
        "| Workers + action, MB | Arm | Round | Held by idle workers, MB"
        " | Available before large, MB | Lowest during large, MB | OOM kills"
        " | Exit warm / large / requests | Workers after large | Restarted | Memory stall, s"
        " | Warm, s | Large, s | Requests, s | Total, s |",
        "|" + " --- |" * 15]
    for r in results:
        phases = [r[name] for name in ("warm", "large", "requests")]
        kills = str(r["oom_kills"])
        if r["oom_victims"]:
            kills += f" ({', '.join(r['oom_victims'])})"
        stall = "n/a" if r["memory_stall_s"] is None else r["memory_stall_s"]
        cells = [
            f"{r['workers_mb']} + {r['action_mb']}", r["arm"], r["round"], r["idle_workers_mb"],
            r["available_before_large_mb"], r["large"]["lowest_mb"], kills,
            " / ".join(str(r[name]["exit"]) for name in ("warm", "large", "requests")),
            r["workers_after_large"], r["restarted_workers"], stall, *(f"{p['wall_s']:.1f}" for p in phases),
            f"{sum(p['wall_s'] for p in phases):.1f}"]
        lines.append("| " + " | ".join(map(str, cells)) + " |")
    lines += ["", f"{len(results)} of {args.expect} cells."]
    if results:
        gap = max(r["large"]["largest_gap_ms"] for r in results)
        lines.append(f"Largest gap between two samples during large: {gap} ms.")
    print("\n".join(lines))
    failed = any(r[name]["exit"] for r in results for name in ("warm", "large", "requests"))
    sys.exit(failed or len(results) != args.expect)


def summary(args):
    """Counts jobs, because a job whose runner was lost leaves no results."""
    tries = {}
    for line in args.jobs.read_text().splitlines():
        name, conclusion = json.loads(line)
        if found := re.fullmatch(r"workers and action (\d+) (\d+) MB, (\w+), try \d+", name):
            workers_mb, action_mb, arm = found.groups()
            tries.setdefault((int(workers_mb), int(action_mb), arm), []).append(conclusion)
    print("| Workers + action, MB | Arm | Tries | Passed | Failed or lost the runner |")
    print("|" + " --- |" * 5)
    for (workers_mb, action_mb, arm), conclusions in sorted(tries.items()):
        passed = conclusions.count("success")
        print(f"| {workers_mb} + {action_mb} | {arm} | {len(conclusions)} | {passed}"
              f" | {len(conclusions) - passed} |")
    sys.exit(sum(map(len, tries.values())) != args.expect)


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(required=True)
    command = commands.add_parser("measure")
    command.set_defaults(run=measure)
    command.add_argument("bazel")
    command.add_argument("out", type=pathlib.Path)
    command.add_argument("--workers-mb", type=int, required=True)
    command.add_argument("--action-mb", type=int, required=True)
    command.add_argument("--arm", choices=["master", "fix"], required=True)
    command.add_argument("--rounds", type=int, default=1)
    command.add_argument("--phase-timeout", type=int, default=120, help="seconds")
    command = commands.add_parser("table")
    command.set_defaults(run=table)
    command.add_argument("out", type=pathlib.Path)
    command.add_argument("--expect", type=int, required=True)
    command = commands.add_parser("summary")
    command.set_defaults(run=summary)
    command.add_argument("jobs", type=pathlib.Path, help="one [name, conclusion] per line")
    command.add_argument("--expect", type=int, required=True)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
