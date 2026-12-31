"""Compares garbage collector settings of the Bazel server: memory, wall time and CPU of a large build.

Usage: server-gc.py synthetic|real <work folder with bazel and, for real, ws> <stop time in epoch seconds>
"""
import json
import math
import os
import pathlib
import re
import shutil
import statistics
import subprocess
import sys
import time

MEMORY_LIMIT = -15.0
MEMORY_SHARE = 7 / 8
TIME_LIMIT = 2.0
MIN_ROUNDS = 8
MAX_ROUNDS = 16
MIN_LIVE = 1024
AIM_LIVE = 1200
RUN_TIMEOUT = 1800
INTERVAL = 0.2
IDLE_SECONDS = 5

COMMON = [
    "-XX:MaxHeapFreeRatio=30",
    "-XX:MinHeapFreeRatio=10",
    "-XX:+UnlockExperimentalVMOptions",
    "-XX:G1ExpandByPercentOfAvailable=5",
    "-XX:TrimNativeHeapInterval=10000",
    "-XX:+UseStringDeduplication",
    "-XX:MaxRAMPercentage=50",
]
BASE = "parallel"
SECOND_BASE = "g1"
VARIANTS = {
    "parallel": ["-XX:+UseParallelGC"],
    "g1": ["-XX:+UseG1GC"],
    "parallel-ratio19": ["-XX:+UseParallelGC", "-XX:GCTimeRatio=19"],
    "g1-ratio9": ["-XX:+UseG1GC", "-XX:GCTimeRatio=9"],
    "serial": ["-XX:+UseSerialGC", "-XX:-ShrinkHeapInSteps"],
}
REAL_TARGETS = ["//build/dist-tool-guards:distribution_build_scripts_paths", "//build:idea_community"]
GC_THREADS = ("GC Thread", "G1 ", "VM Thread", "StringD")

WORK_TARGETS = 20
WORK_ACTIONS = 20
WORK_PACKAGES = 100
MIN_WORK_PACKAGES = 25
LIB_PACKAGES = 400
LIB_TARGETS = 50
FIRST_VALUES = 200

DEFS = '''
Info = provider(fields = ["files", "values"])

def _lib_impl(ctx):
    values = ["%s/value/%d" % (ctx.label, i) for i in range(ctx.attr.values)]
    return [
        DefaultInfo(files = depset()),
        Info(values = depset(values, transitive = [d[Info].values for d in ctx.attr.deps]), files = depset()),
    ]

lib = rule(
    implementation = _lib_impl,
    attrs = {"deps": attr.label_list(), "values": attr.int()},
)

def _work_impl(ctx):
    before = depset(transitive = [d[Info].files for d in ctx.attr.deps])
    outs = []
    for i in range(ctx.attr.count):
        out = ctx.actions.declare_file("%s.%d" % (ctx.label.name, i))
        ctx.actions.run(
            executable = "/bin/cp",
            arguments = [ctx.file.src.path, out.path],
            inputs = depset([ctx.file.src], transitive = [before]),
            outputs = [out],
            mnemonic = "GcLoad",
            use_default_shell_env = True,
        )
        outs.append(out)
    return [DefaultInfo(files = depset()), Info(files = depset(outs, transitive = [before]), values = depset())]

work = rule(
    implementation = _work_impl,
    attrs = {
        "count": attr.int(),
        "deps": attr.label_list(),
        "src": attr.label(allow_single_file = True),
    },
)

def _top_impl(ctx):
    files = depset(transitive = [d[Info].files for d in ctx.attr.deps])
    return [DefaultInfo(files = depset()), OutputGroupInfo(gcload = files)]

top = rule(implementation = _top_impl, attrs = {"deps": attr.label_list()})
'''


class Failed(Exception):
    pass


def say(text):
    print(text, flush=True)


def median_interval(values):
    """An interval that holds the median with at least 90%, without assumptions about the distribution."""
    values, n, tail, k = sorted(values), len(values), 0.0, 0
    while k < n:
        tail += math.comb(n, k) / 2**n
        if tail > 0.05:
            break
        k += 1
    return (values[k - 1], values[n - k]) if k else None


def change(before, after):
    return (after / before - 1) * 100


def changes(rounds, base, variant, key):
    return [change(r[base][key], r[variant][key]) for r in rounds if base in r and variant in r]


def judge(peak, end, wall):
    """Each argument is the change per round in percent."""
    if len(wall) < MIN_ROUNDS:
        return f"UNCLEAR: {len(wall)} rounds, {MIN_ROUNDS} are needed"
    needed = math.ceil(MEMORY_SHARE * len(wall))
    if max(sum(c <= MEMORY_LIMIT for c in side) for side in (peak, end)) < needed:
        return "NO GAIN: memory doesn't fall enough"
    low, high = median_interval(wall)
    if low > TIME_LIMIT:
        return "TOO SLOW"
    if high > TIME_LIMIT:
        return f"UNCLEAR: memory falls enough, but the noise hides a {TIME_LIMIT:g}% time difference"
    return "PASS"


def parse_gc_log(text):
    pauses, full, count = 0.0, 0, 0
    live = []
    for line in text.splitlines():
        match = re.search(r"GC\(\d+\) (Pause \w+).*? (\d+)M->(\d+)M\(\d+M\) ([\d.]+)ms\s*$", line)
        if not match:
            continue
        if "(System.gc())" in line:
            live.append(int(match[3]))
            continue
        count += 1
        full += match[1] == "Pause Full"
        pauses += float(match[4]) / 1000
    return {"pause": pauses, "pauses": count, "full": full}, live


def local_actions(text):
    match = re.findall(r"^INFO: [\d,]+ process(?:es)?: (.*)\.$", text, re.M)
    if not match:
        return 0
    local = re.search(r"([\d,]+) local\b", match[-1])
    return int(local[1].replace(",", "")) if local else 0


def cpu_seconds(path):
    fields = path.read_text().rsplit(")", 1)[1].split()
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


def server_cpu(pid):
    gc = 0.0
    for task in pathlib.Path(f"/proc/{pid}/task").iterdir():
        try:
            if (task / "comm").read_text().startswith(GC_THREADS):
                gc += cpu_seconds(task / "stat")
        except (FileNotFoundError, ProcessLookupError):
            pass
    return cpu_seconds(pathlib.Path(f"/proc/{pid}/stat")), gc


def kb_fields(path):
    return {k: int(v.split()[0]) / 1024 for k, v in re.findall(r"^(\w+):\s+(\d+ kB)$", pathlib.Path(path).read_text(), re.M)}


def steal():
    fields = [int(f) for f in pathlib.Path("/proc/stat").read_text().splitlines()[0].split()[1:9]]
    return fields[7], sum(fields)


def heap_mb():
    return int(kb_fields("/proc/meminfo")["MemTotal"]) * 3 // 8


def generate(ws, packages, values):
    root = ws / "gcload"
    shutil.rmtree(root, ignore_errors=True)

    def write(name, text):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    write("defs.bzl", DEFS)
    public = 'package(default_visibility = ["//visibility:public"])\n'
    deps = []
    for p in range(LIB_PACKAGES):
        lines = ['load("//gcload:defs.bzl", "lib")\n', public]
        for t in range(LIB_TARGETS):
            before = [f":t{t - 1}"] if t else []
            lines.append(f'lib(name = "t{t}", deps = {json.dumps(before)}, values = {values})\n')
        write(f"lib{p}/BUILD.bazel", "".join(lines))
        deps.append(f"//gcload/lib{p}:t{LIB_TARGETS - 1}")
    for p in range(packages):
        lines = ['load("//gcload:defs.bzl", "work")\n', public]
        for t in range(WORK_TARGETS):
            before = [f":t{t - 1}"] if t else []
            lines.append(f'work(name = "t{t}", src = "src.txt", count = {WORK_ACTIONS}, deps = {json.dumps(before)})\n')
        write(f"work{p}/BUILD.bazel", "".join(lines))
        write(f"work{p}/src.txt", f"{p}\n")
        deps.append(f"//gcload/work{p}:t{WORK_TARGETS - 1}")
    write("BUILD.bazel", f'load("//gcload:defs.bzl", "top")\ntop(name = "top", deps = {json.dumps(deps)})\n')


def order(number):
    names = list(VARIANTS)
    shift = number // 2 % len(names)
    names = names[shift:] + names[:shift]
    return names[::-1] if number % 2 else names


class Bench:
    def __init__(self, name, work, stop):
        self.name, self.work, self.stop = name, work, stop
        self.ws, self.logs, self.base = work / "ws", work / "logs", work / "root/ob"
        self.heap = heap_mb()
        self.packages, self.values, self.count = WORK_PACKAGES, 0, 0
        self.rounds, self.dropped = [], {}

    def startup(self, variant):
        line = [str(self.work / "bazel"), "--nohome_rc", "--nosystem_rc"]
        if self.name == "synthetic":
            line.append("--noworkspace_rc")
        line += [f"--output_user_root={self.work / 'root'}", f"--output_base={self.base}"]
        flags = COMMON + VARIANTS[variant] + [f"-Xmx{self.heap}m", f"-Xlog:gc:file={self.logs / 'gc.log'}:uptime:filecount=0"]
        return line + [f"--host_jvm_args={flag}" for flag in flags]

    def command(self, variant, extra):
        self.count += 1
        line = self.startup(variant) + [
            "build", "--noannounce_rc", "--color=no", "--curses=no", "--show_progress_rate_limit=60",
            "--notrack_incremental_state", "--nokeep_state_after_build", "--lockfile_mode=update",
            "--disk_cache=", "--remote_cache=", "--symlink_prefix=/", "--spawn_strategy=local",
            "--strategy=GcLoad=local", "--jobs=auto", "--local_resources=cpu=HOST_CPUS*.75",
            "--norun_validations", "--output_groups=gcload", f"--action_env=GCLOAD_RUN={self.count}",
        ]
        return line + extra + (REAL_TARGETS if self.name == "real" else []) + ["//gcload:top"]

    def shutdown(self, variant):
        subprocess.run(self.startup(variant) + ["shutdown"], cwd=self.ws, stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=300, check=True)

    def server_pid(self):
        try:
            pid = int((self.base / "server/server.pid.txt").read_text())
            return pid if pathlib.Path(f"/proc/{pid}").exists() else None
        except (FileNotFoundError, ValueError):
            return None

    def watch(self, process, begin):
        samples, available = [], []
        while process.poll() is None:
            if time.monotonic() - begin > RUN_TIMEOUT:
                process.kill()
                process.wait()
                raise Failed("timeout")
            available.append(kb_fields("/proc/meminfo")["MemAvailable"])
            pid = self.server_pid()
            if pid:
                try:
                    status = kb_fields(f"/proc/{pid}/status")
                    if "VmRSS" in status:
                        samples.append((status["VmRSS"], status["VmHWM"], *server_cpu(pid)))
                except (FileNotFoundError, ProcessLookupError):
                    pass
            time.sleep(INTERVAL)
        return samples, available

    def run(self, variant, label, extra=()):
        log_path, gc_path = self.logs / f"{label}.log", self.logs / "gc.log"
        gc_path.unlink(missing_ok=True)
        stolen, total = steal()
        try:
            begin = time.monotonic()
            with open(log_path, "w") as log:
                process = subprocess.Popen(self.command(variant, list(extra)), cwd=self.ws, stdout=log, stderr=log)
            samples, available = self.watch(process, begin)
            wall = time.monotonic() - begin
            text = log_path.read_text(errors="replace")
            if process.returncode != 0:
                raise Failed(f"exit {process.returncode}")
            pid = self.server_pid()
            if not pid or not samples:
                raise Failed("the server is gone")
            cpu, gc_cpu = samples[-1][2:]
            gc, live = parse_gc_log(gc_path.read_text())
            time.sleep(IDLE_SECONDS)
            idle = kb_fields(f"/proc/{pid}/status").get("VmRSS", 0)
            shutil.copy(gc_path, self.logs / f"{label}.gc.log")
            expected = self.packages * WORK_TARGETS * WORK_ACTIONS
            if local_actions(text) != expected:
                raise Failed(f"{local_actions(text)} local actions, {expected} expected")
            if gc["pauses"] == 0 or gc_cpu <= 0:
                raise Failed("no garbage collection was measured")
        except Failed as error:
            if log_path.exists():
                say("\n".join(log_path.read_text(errors="replace").splitlines()[-60:]))
            self.shutdown_quietly(variant)
            raise Failed(f"{label}: {error}")
        self.shutdown(variant)
        stolen_after, total_after = steal()
        result = {
            "wall": wall, "cpu": cpu, "gc_cpu": gc_cpu, "gc_pause": gc["pause"], "pauses": gc["pauses"],
            "full": gc["full"], "peak": max(s[1] for s in samples), "end": samples[-1][0], "idle": idle,
            "mean": statistics.mean(s[0] for s in samples), "available": min(available),
            "steal": 100 * (stolen_after - stolen) / max(total_after - total, 1),
        }
        say(f"RAW {self.name} {label} {variant} " + " ".join(f"{k}={v:.2f}" for k, v in result.items()))
        return result, live

    def shutdown_quietly(self, variant):
        try:
            self.shutdown(variant)
        except (subprocess.SubprocessError, OSError):
            pid = self.server_pid()
            if pid:
                os.kill(pid, 9)

    def live(self, label):
        result, live = self.run(BASE, label, ["--experimental_force_gc_before_discard_analysis_cache"])
        if not live:
            raise Failed(f"{label}: the analysis data wasn't discarded")
        say(f"LIVE {self.name} {label}: {live[0]} MB at the end of analysis, {self.values} strings per library")
        return live[0], result["wall"]

    def prepare(self):
        self.logs.mkdir()
        generate(self.ws, self.packages, self.values)
        for attempt in range(3):
            try:
                self.run(BASE, f"fetch-{attempt}")
                break
            except Failed as error:
                say(str(error))
                if attempt == 2:
                    raise
        live, wall = self.live("live-0")
        if live < MIN_LIVE:
            first, self.values = live, FIRST_VALUES
            generate(self.ws, self.packages, self.values)
            live, wall = self.live("live-1")
            if live <= first:
                raise Failed("the strings don't add live heap")
            self.values = max(1, math.ceil(FIRST_VALUES * (AIM_LIVE - first) / (live - first)))
            generate(self.ws, self.packages, self.values)
            live, wall = self.live("live-2")
        if live < MIN_LIVE:
            raise Failed(f"only {live} MB of live heap, {MIN_LIVE} are needed")
        while (self.packages > MIN_WORK_PACKAGES
               and time.time() + 1.2 * wall * len(VARIANTS) * MIN_ROUNDS > self.stop):
            self.packages //= 2
            generate(self.ws, self.packages, self.values)
            wall = self.run(BASE, f"shorter-{self.packages}")[0]["wall"]
        say(f"LOAD {self.name}: {live} MB live, {self.packages * WORK_TARGETS * WORK_ACTIONS} actions,"
            f" {wall:.0f} s, heap limit {self.heap} MB")
        for variant in VARIANTS:
            if variant != BASE:
                self.try_run(variant, f"warmup-{variant}")

    def try_run(self, variant, label):
        try:
            return self.run(variant, label)[0]
        except Failed as error:
            if variant == BASE:
                raise
            self.dropped[variant] = str(error)
            say(f"DROPPED {variant}: {error}")
            return None

    def measure(self):
        longest = 0
        for number in range(MAX_ROUNDS):
            begin = time.time()
            if begin + 1.2 * longest > self.stop:
                say(f"Out of time after {number} rounds")
                break
            results = {}
            for variant in order(number):
                if variant not in self.dropped:
                    result = self.try_run(variant, f"round-{number + 1}-{variant}")
                    if result:
                        results[variant] = result
            self.rounds.append(results)
            longest = max(longest, time.time() - begin)

    def report(self):
        say(f"LIMITS peak or end memory at least {-MEMORY_LIMIT:g}% lower in {MEMORY_SHARE:.1%} of the rounds,"
            f" wall time at most {TIME_LIMIT:g}% longer (median and its 90% interval), {MIN_ROUNDS} rounds or more")
        keys = ("wall", "cpu", "gc_cpu", "gc_pause", "full", "peak", "end", "idle", "mean", "available", "steal")
        say("MEDIAN " + " ".join(f"{k:>10}" for k in ("variant         ",) + keys))
        for variant in VARIANTS:
            data = [r[variant] for r in self.rounds if variant in r]
            if data:
                say(f"MEDIAN {variant:16} " + " ".join(f"{statistics.median(d[k] for d in data):10.1f}" for k in keys))
        for base in (BASE, SECOND_BASE):
            for variant in VARIANTS:
                if variant != base:
                    self.compare(base, variant)

    def compare(self, base, variant):
        kind = "VERDICT" if base == BASE else "COMPARE"
        title = f"{kind} {self.name} {variant} against {base}:"
        if variant in self.dropped or base in self.dropped:
            say(f"{title} FAILED: {self.dropped.get(variant) or self.dropped[base]}")
            return
        peak, end, wall = (changes(self.rounds, base, variant, k) for k in ("peak", "end", "wall"))
        say(f"{title} {judge(peak, end, wall)}")
        if not wall:
            return
        interval = median_interval(wall)
        text = f"{interval[0]:+.1f}% to {interval[1]:+.1f}%" if interval else "too few rounds"
        for label, side in (("peak", peak), ("end", end)):
            say(f"  {label} memory: median {statistics.median(side):+.1f}%,"
                f" {sum(c <= MEMORY_LIMIT for c in side)} of {len(side)} rounds within the limit")
        say(f"  wall time: median {statistics.median(wall):+.1f}%, 90% interval {text}")
        say("  wall time per round: " + " ".join(f"{c:+.1f}%" for c in wall))


def main(name, work, stop):
    bench = Bench(name, pathlib.Path(work), float(stop))
    try:
        bench.prepare()
        bench.measure()
    except Failed as error:
        say(f"STOPPED {name}: {error}")
        if not bench.rounds:
            say(f"VERDICT {name}: FAILED, no result: {error}")
            return 1
    bench.report()
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
