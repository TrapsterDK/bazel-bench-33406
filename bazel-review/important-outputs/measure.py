"""Compares Bazel binaries on a target with 4,000 external files and a large external source directory.

For each binary in turn, with an empty output base each time:
  download: a new server restores the repo from the remote repo contents cache and downloads the files.
  present:  the same server builds a second target with the same files, which are on disk by now.
"""

import argparse
import collections
import ctypes
import json
import os
import pathlib
import shutil
import socket
import statistics
import subprocess
import sys
import time

FILES = 4000
TREE_FILES = 2000
CASES = (("download", "//:first"), ("present", "//:second"))
HANDLER = "Informing important output handler of top-level outputs"
METRICS = {
    "wall_s": "whole command, s",
    "handler_s": f"'{HANDLER}', s",
    "compose_s": "'compose prefetches' in the handler, s",
    "cpu_s": "CPU time of the server from its start to the end of the build, s",
}

REPO_BZL = f"""
def _impl(ctx):
    print("JUST FETCHED")
    ctx.file("BUILD", \"\"\"
filegroup(name = "files", srcs = glob(["f/**"]), visibility = ["//visibility:public"])
exports_files(["tree"])
\"\"\")
    for i in range({FILES}):
        ctx.file("f/%d/%d.txt" % (i // 100, i), ("file %d " % i) * 200)
    for i in range({TREE_FILES}):
        ctx.file("tree/%d/%d.txt" % (i // 100, i), ("tree %d " % i) * 200)
    return ctx.repo_metadata(reproducible = True)

many = repository_rule(_impl)
"""
SRCS = '["@many//:files", "@many//:tree"]'
WORKSPACE = {
    "MODULE.bazel": 'many = use_repo_rule("//:repo.bzl", "many")\nmany(name = "many")\n',
    "repo.bzl": REPO_BZL,
    "BUILD.bazel": "".join(f'filegroup(name = "{n}", srcs = {SRCS})\n' for n in ("first", "second")),
}


def cpu_seconds(pid):
    """The user and kernel time that a process has used so far."""
    if sys.platform != "win32":
        with open(f"/proc/{pid}/stat", encoding="utf-8") as f:
            fields = f.read().rpartition(")")[2].split()
        return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel32.OpenProcess.restype = ctypes.c_void_p
    kernel32.OpenProcess.argtypes = [ctypes.c_uint32, ctypes.c_int, ctypes.c_uint32]
    kernel32.GetProcessTimes.argtypes = [ctypes.c_void_p] + [ctypes.POINTER(ctypes.c_uint64)] * 4
    kernel32.CloseHandle.argtypes = [ctypes.c_void_p]
    process_query_limited_information = 0x1000
    handle = kernel32.OpenProcess(process_query_limited_information, False, pid)
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        created, exited, kernel, user = (ctypes.c_uint64() for _ in range(4))
        if not kernel32.GetProcessTimes(handle, *map(ctypes.byref, (created, exited, kernel, user))):
            raise ctypes.WinError(ctypes.get_last_error())
        return (kernel.value + user.value) / 1e7
    finally:
        kernel32.CloseHandle(handle)


class Bazel:
    def __init__(self, name, binary, out, port):
        self.name = name
        self.binary = binary
        self.out = out
        self.output_base = out / f"base-{name}"
        self.port = port
        self.jvm_args = ()

    def run(self, *args):
        command = [
            self.binary, "--ignore_all_rc_files", f"--output_user_root={self.out / 'root'}",
            f"--output_base={self.output_base}", "--experimental_remote_repo_contents_cache",
            "--host_jvm_args=-Xmx3g", *(f"--host_jvm_args={arg}" for arg in self.jvm_args),
            *args, "--noannounce_rc", "--color=no", "--curses=no",
        ]
        result = subprocess.run(
            command, cwd=self.out / "ws", stdin=subprocess.DEVNULL, capture_output=True,
            encoding="utf-8", errors="replace")
        if result.returncode:
            sys.exit(f"{self.name} {args[0]}: exit {result.returncode}\n{result.stderr[-5000:]}")
        return result.stderr

    def build(self, target, *args):
        profile = self.out / "profile.json"
        start = time.monotonic()
        log = self.run(
            "build", target, f"--remote_cache=grpc://localhost:{self.port}", "--auth_enabled=false",
            f"--repository_cache={self.out / 'repo_cache'}", "--repo_contents_cache=",
            f"--profile={profile}", "--noslim_profile", "--noshow_progress", "--show_result=0", *args)
        wall = time.monotonic() - start
        with open(profile, encoding="utf-8", errors="replace") as f:
            events = [e for e in json.load(f)["traceEvents"] if e.get("ph") == "X"]
        return wall, events, "JUST FETCHED" in log

    def server_pid(self):
        return int((self.output_base / "server" / "server.pid.txt").read_text())

    def files_on_disk(self):
        repos = [d for d in (self.output_base / "external").glob("*many") if d.is_dir()]
        return sum(len(files) for repo in repos for _, _, files in os.walk(repo / "f"))

    def expunge(self):
        self.run("clean", "--expunge")


def handler_window(events, target):
    spans = [e for e in events if e["name"].startswith(HANDLER) and e["name"].endswith(target)]
    if len(spans) != 1:
        sys.exit(f"{len(spans)} handler spans for {target} instead of 1")
    span = spans[0]
    end = span["ts"] + span["dur"]
    return span, [e for e in events if e is not span and span["ts"] <= e["ts"] <= end]


def summarize(events, target):
    span, inside = handler_window(events, target)
    calls = sorted(
        (e["ts"], e["ts"] + e["dur"])
        for e in inside if e["name"] == "compose prefetches" and e["tid"] == span["tid"])
    # The prefetch of a source directory contains another one for its files: count that time once.
    covered = end = 0
    for a, b in calls:
        covered += max(0, b - max(a, end))
        end = max(end, b)
    return {"handler_s": span["dur"] / 1e6, "compose_s": covered / 1e6, "calls": len(calls)}


def fill_cache(bazel):
    if not bazel.build("//:first")[2]:
        sys.exit("the first build didn't fetch the repo")
    bazel.expunge()


def measure(bazel, cases):
    """Runs the cases, each from the same starting state, and checks that they are what they claim to be."""
    results = {}
    for case, target in cases:
        if case == "present" and bazel.files_on_disk() != FILES:
            sys.exit(f"{bazel.name}: {bazel.files_on_disk()} of {FILES} files on disk after the first build")
        wall, events, fetched = bazel.build(target)
        if fetched:
            sys.exit(f"{bazel.name} {case}: the repo didn't come from the remote cache")
        result = {"wall_s": wall, **summarize(events, target)}
        if case == "download":
            result["cpu_s"] = cpu_seconds(bazel.server_pid())
        if result["calls"] < FILES if bazel.name not in ("group", "dirs") else result["calls"] > FILES / 100:
            sys.exit(f"{bazel.name} {case}: unexpected number of prefetches in the handler: {result['calls']}")
        results[case] = result
    bazel.expunge()
    return results


def print_table(results, names, cases):
    pairs = [("base", name) for name in names[1:]] + ([("group", "dirs")] if "dirs" in names else [])
    print("\n| Case | Metric | " + " | ".join(names) + " | " + " | ".join(f"{b} below {a}" for a, b in pairs) + " |")
    print("| --- " * (2 + len(names) + len(pairs)) + "|")
    for case, _ in cases:
        runs = {name: [r[case] for r in results[name]] for name in names}
        print(f"| {case} | prefetches in the handler | "
              + " | ".join(str(statistics.median(r["calls"] for r in runs[n])) for n in names) + " |" + " |" * len(pairs))
        for key, label in METRICS.items():
            if key not in runs[names[0]][0]:
                continue
            values = {name: [r[key] for r in runs[name]] for name in names}
            cells = [f"{statistics.median(v):.3f} ({min(v):.3f} to {max(v):.3f})" for v in values.values()]
            for a, b in pairs:
                change = statistics.median(y - x for x, y in zip(values[a], values[b]))
                lower = sum(y < x for x, y in zip(values[a], values[b]))
                cells.append(f"{lower} of {len(values[a])}, median change {change:+.3f}")
            print(f"| {case} | {label} | " + " | ".join(cells) + " |")
    sys.stdout.flush()


def profile_breakdown(bazel):
    """Prints how often each kind of recorded operation ran during the handler and how long it took."""
    for case, target in CASES:
        _, events, _ = bazel.build(target, "--record_full_profiler_data")
        span, inside = handler_window(events, target)
        print(f"\n{bazel.name} {case}: handler {span['dur'] / 1e6:.3f} s with every operation recorded (slower than normal)")
        totals = collections.defaultdict(lambda: [0, 0])
        for e in inside:
            total = totals[(e["tid"] == span["tid"], e.get("cat", ""))]
            total[0] += 1
            total[1] += e["dur"]
        for (own, category), (count, dur) in sorted(totals.items(), key=lambda t: -t[1][1])[:20]:
            print(f"  {'handler thread' if own else 'other threads ':14} {category:35} {count:7} times {dur / 1e3:9.1f} ms")
    bazel.expunge()


def jfr_tool():
    for home in (os.environ.get("JAVA_HOME_21_X64"), os.environ.get("JAVA_HOME")):
        found = home and shutil.which("jfr", path=os.path.join(home, "bin"))
        if found:
            return found
    sys.exit("no jfr tool")


def jfr_options(recording):
    return [
        "-XX:FlightRecorderOptions=stackdepth=256",
        f"-XX:StartFlightRecording=filename={recording.as_posix()},settings=profile,dumponexit=true,"
        "jdk.JavaExceptionThrow#enabled=true,"
        "jdk.InitialEnvironmentVariable#enabled=false,jdk.InitialSystemProperty#enabled=false",
    ]


def print_recording(recording, title):
    """Prints only class and method names and counts: a recording can hold private data."""
    output = subprocess.run(
        [jfr_tool(), "print", "--json", "--stack-depth", "256", "--events",
         "jdk.ExecutionSample,jdk.NativeMethodSample,jdk.JavaExceptionThrow", str(recording)],
        check=True, capture_output=True, encoding="utf-8", errors="replace").stdout
    samples = collections.Counter()
    exceptions = collections.Counter()
    for event in json.loads(output)["recording"]["events"]:
        values = event["values"]
        frames = [
            f"{f['method']['type']['name'].replace('/', '.')}.{f['method']['name']}"
            for f in (values.get("stackTrace") or {}).get("frames", [])
        ]
        if not any(f.startswith("com.google.devtools.build.lib.remote.") for f in frames):
            continue
        own = any(".RemoteImportantOutputHandler." in f for f in frames)
        thread = "handler thread" if own else "other threads"
        caller = next(f for f in frames if f.startswith("com.google.devtools.build."))
        caller = ".".join(caller.split(".")[-2:])
        if event["type"] == "jdk.JavaExceptionThrow":
            exceptions[(thread, values["thrownClass"]["name"].replace("/", "."), caller)] += 1
        else:
            samples[(thread, caller, frames[0])] += 1
    print(f"\n{title}: {sum(samples.values())} samples in remote cache code")
    for (thread, caller, leaf), count in samples.most_common(30):
        print(f"  {count:5} {thread:14} {caller} -> {leaf}")
    print(f"{title}: exceptions")
    for (thread, thrown, caller), count in exceptions.most_common(10):
        print(f"  {count:5} {thread:14} {thrown} in {caller}")
    sys.stdout.flush()


def record(bazel):
    recording = bazel.out / f"{bazel.name}.jfr"
    bazel.jvm_args = jfr_options(recording)
    try:
        bazel.build("//:first")
        bazel.run("shutdown")
        print_recording(recording, f"{bazel.name} download")
    finally:
        recording.unlink(missing_ok=True)
        bazel.jvm_args = ()
    bazel.expunge()


def start_cache(worker, out):
    with socket.socket() as s:
        s.bind(("localhost", 0))
        port = s.getsockname()[1]
    (out / "cas").mkdir()
    (out / "work").mkdir()
    with open(out / "worker.log", "wb") as log:
        process = subprocess.Popen(
            [worker, "--singlejar", f"--listen_port={port}", f"--work_path={out / 'work'}",
             f"--cas_path={out / 'cas'}"],
            stdin=subprocess.DEVNULL, stdout=log, stderr=log)
    for _ in range(120):
        try:
            socket.create_connection(("localhost", port), timeout=1).close()
            return process, port
        except OSError:
            if process.poll() is not None:
                break
            time.sleep(0.5)
    process.terminate()
    sys.exit("the cache server didn't start:\n" + (out / "worker.log").read_text(errors="replace")[-3000:])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--quick", action="store_true", help="only check that the workspace does what it should")
    parser.add_argument("--download-only", action="store_true", help="only time the download case")
    parser.add_argument("--pairs", type=int, default=12)
    parser.add_argument("out", type=pathlib.Path)
    parser.add_argument("worker")
    parser.add_argument("sides", nargs="+", metavar="NAME=BINARY")
    args = parser.parse_args()

    cases = CASES[:1] if args.download_only else CASES
    out = args.out.absolute()
    (out / "ws").mkdir(parents=True)
    for name, content in WORKSPACE.items():
        (out / "ws" / name).write_text(content, encoding="utf-8")
    process, port = start_cache(args.worker, out)
    try:
        sides = [Bazel(*side.split("=", 1), out, port) for side in args.sides]
        fill_cache(sides[0])
        for side in sides:
            measure(side, cases)
        if args.quick:
            print("the workspace works", flush=True)
            return
        results = {side.name: [] for side in sides}
        for number in range(args.pairs):
            for side in sides if number % 2 == 0 else reversed(sides):
                result = measure(side, cases)
                results[side.name].append(result)
                print(json.dumps({"round": number + 1, "bazel": side.name, **result}), flush=True)
        print_table(results, [side.name for side in sides], cases)
        if args.download_only:
            return
        for side in sides:
            profile_breakdown(side)
            record(side)
    finally:
        process.terminate()


if __name__ == "__main__":
    main()
