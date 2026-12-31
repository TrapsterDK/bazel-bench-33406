"""Compares two Bazel binaries on path mapped actions that take whole source directories.

Usage: python run.py BASE FIX OUTPUT_BASE [--pairs=5] [--cases=synthetic,rust]

Builds each case once with BASE first, whose failure is an error of the benchmark. Prints PASS or
FAIL per case and adds it to summary.md in the current directory. Fails itself only if a measurement
is invalid.
"""

import argparse
import collections
import ctypes
import gzip
import hashlib
import json
import os
import pathlib
import re
import shutil
import statistics
import subprocess
import sys
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent
CASES = {
    "synthetic": {"prepare": ["//synthetic:prepare"], "target": "//synthetic:reads"},
    "rust": {"prepare": [], "target": "//:crates"},
}
FLAGS = [
    "--experimental_output_paths=strip",
    "--color=no",
    "--curses=no",
    "--show_progress_rate_limit=60",
]
SPANS = {
    "sandbox.createInputs": "create_s",
    "sandbox.delete": "delete_s",
    "trashPath.deleteTree": "background_delete_s",
}
LABELS = {
    "wall_s": "wall time, s",
    "create_s": "sandbox.createInputs, sum of slots, s",
    "delete_s": "sandbox.delete, sum of slots, s",
    "background_delete_s": "deletion in the background during the build, s",
    "drain_s": "deletion still running after the build, s",
    "cpu_s": "CPU of the machine until that deletion ended, s",
    "disk_gb": "most disk space used until then, GB",
}


class Invalid(Exception):
    pass


class BuildFailed(Exception):
    pass


class Bazel:
    def __init__(self, name, binary, workspace, output_base):
        self.name = name
        self.command = [
            str(pathlib.Path(binary).resolve()), "--ignore_all_rc_files", f"--output_base={output_base}"]
        self.workspace = workspace

    def __call__(self, command, *args, tries=1):
        flags = FLAGS if command == "build" else []
        for left in reversed(range(tries)):
            result = subprocess.run(
                [*self.command, command, *flags, *args], cwd=self.workspace,
                capture_output=True, text=True, encoding="utf-8", errors="replace")
            if result.returncode == 0:
                return result
            print(result.stderr[-8000:], flush=True)
            if left:
                time.sleep(20)
        raise BuildFailed(f"{self.name}: bazel {command} failed with {result.returncode}")

    def server_log(self):
        return pathlib.Path(self("info", "server_log").stdout.strip())


def machine_cpu():
    """Returns the seconds that all processors were busy since the machine started."""
    idle, kernel, user = (ctypes.c_ulonglong() for _ in range(3))
    if not ctypes.windll.kernel32.GetSystemTimes(*map(ctypes.byref, (idle, kernel, user))):
        raise ctypes.WinError()
    # The kernel time includes the idle time. The unit is 100 ns.
    return (kernel.value + user.value - idle.value) / 1e7


def is_link(path):
    return os.path.islink(path) or os.path.isjunction(path)


def snapshot(root):
    """Maps every path below root to its digest, without following links below root."""
    files = {}
    pending = [pathlib.Path(root)]
    while pending:
        for path in pending.pop().iterdir():
            name = path.relative_to(root).as_posix()
            if is_link(path):
                files[name] = "link"
            elif path.is_dir():
                files[name] = "directory"
                pending.append(path)
            else:
                with open(path, "rb") as file:
                    files[name] = hashlib.file_digest(file, "sha256").hexdigest()
    return files


def changed(before, after):
    return sorted(name for name in before.keys() | after.keys() if before.get(name) != after.get(name))


def spans(profile):
    with gzip.open(profile, "rt", encoding="utf-8") as file:
        events = json.load(file)["traceEvents"]
    sums = dict.fromkeys(SPANS.values(), 0.0)
    for event in events:
        if event.get("name") in SPANS:
            sums[SPANS[event["name"]]] += event.get("dur", 0) / 1e6
    return sums


def sandboxed(log):
    """Returns the number of actions that Bazel says it ran in the sandbox of hard links."""
    match = re.search(r"processes?:.*?\b([\d,]+) hardlink-sandbox", log)
    return int(match[1].replace(",", "")) if match else 0


class DiskUse:
    """Records the most disk space taken since the start."""

    def __init__(self, path):
        self.path = path
        self.done = threading.Event()
        self.thread = threading.Thread(target=self.watch)

    def free(self):
        return shutil.disk_usage(self.path).free

    def watch(self):
        while not self.done.wait(0.2):
            self.least = min(self.least, self.free())

    def __enter__(self):
        self.start = self.least = self.free()
        self.thread.start()
        return self

    def __exit__(self, *_):
        self.done.set()
        self.thread.join()

    def gigabytes(self):
        return (self.start - self.least) / 1e9


def pending(output_base):
    trash = output_base / "sandbox" / "_moved_trash_dir"
    return sorted(path.name for path in trash.iterdir()) if trash.exists() else []


def given_up(server_log):
    """Maps the trees that this server failed to delete, which it doesn't try again, to its warnings."""
    lines = server_log.read_text(encoding="utf-8", errors="replace").splitlines()
    warnings = {}
    for i, line in enumerate(lines):
        if match := re.search(r"Failed to delete tree (\S+) \(originally", line):
            warnings[re.split(r"[/\\]", match[1])[-1]] = " | ".join(lines[i:i + 3])
    return warnings


def wait_for_deletion(bazel, output_base, server_log, moment):
    """Waits until the running server emptied its trash or gave up on all that is left in it.

    Returns the seconds that took and the trees left behind.
    """
    start = time.monotonic()
    while left := pending(output_base):
        warnings = given_up(server_log)
        stuck = time.monotonic() - start > 1800
        if stuck or warnings.keys() >= set(left):
            took = time.monotonic() - start
            print(f"{bazel.name}, {moment}: {len(left)} trees left behind", flush=True)
            for name in left[:10]:
                tree = output_base / "sandbox" / "_moved_trash_dir" / name
                files = [os.path.join(folder, file) for folder, _, files in os.walk(tree) for file in files]
                print(f"  {name}: {warnings.get(name, 'no warning')}\n  {len(files)} files: {files[:20]}", flush=True)
            if stuck:
                raise Invalid(f"{bazel.name}, {moment}: the trash was not emptied and Bazel didn't say why")
            return took, len(left)
        time.sleep(0.1)
    return time.monotonic() - start, 0


def stop(bazel, output_base, moment):
    """Stops the server after its deletions, returns the number of trees left behind."""
    _, left = wait_for_deletion(bazel, output_base, bazel.server_log(), moment)
    bazel("shutdown")
    return left


def empty_trash(bazel, output_base):
    """Lets the first build of a new server delete what an earlier one left behind."""
    if pending(output_base):
        bazel("shutdown")
        bazel("build", *CASES["synthetic"]["prepare"])
        if stop(bazel, output_base, "second try"):
            raise Invalid(f"{bazel.name}: a new server can't empty the trash either")


def write_sources(workspace, directories=4, files=3000):
    synthetic = workspace / "synthetic"
    sizes = {"small": 3} | {f"big{i}": files for i in range(directories)}
    for directory, count in sizes.items():
        for i in range(count):
            path = synthetic / directory / f"part{i // 100}" / f"file{i}.h"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(f"// {directory} {i}\n".encode() * 100)


def source_state(workspace, output_base):
    state = {f"synthetic/{name}": digest for name, digest in snapshot(workspace / "synthetic").items()}
    repositories = [path for path in (output_base / "external").glob("*http_archive+*") if path.is_dir()]
    if not repositories:
        raise Invalid("found no crates to watch")
    for repository in repositories:
        state |= {f"{repository.name}/{name}": digest for name, digest in snapshot(repository).items()}
    return state


def check_staging(bazel, output_base, linked):
    """Checks with one kept sandbox that this binary links a directory, or doesn't."""
    bazel("clean")
    bazel("build", "--sandbox_debug", *CASES["synthetic"]["prepare"])
    kept = list((output_base / "sandbox" / "hardlink-sandbox").glob("*/execroot/_main/synthetic/small"))
    if not kept or any(is_link(path) != linked for path in kept):
        raise Invalid(f"{bazel.name}: expected {'a link' if linked else 'a directory'}, "
                      f"found {[(str(path), is_link(path)) for path in kept]}")
    stop(bazel, output_base, "check of the staging")


def check_cases(bazel, output_base, cases):
    """Builds every case with the unpatched binary, so that a broken setup isn't blamed on the change."""
    for case in cases:
        bazel("clean")
        try:
            bazel("build", CASES[case]["target"])
        except BuildFailed as error:
            raise Invalid(f"benchmark error, the {case} case is broken without the change: {error}") from error
    stop(bazel, output_base, "first builds")


def measure(bazel, case, output_base, profile):
    empty_trash(bazel, output_base)
    bazel("clean")
    if CASES[case]["prepare"]:
        bazel("build", *CASES[case]["prepare"])
    left_before = stop(bazel, output_base, f"{case}, before the measured build")
    server_log = bazel.server_log()
    with DiskUse(output_base) as disk:
        cpu = machine_cpu()
        start = time.monotonic()
        log = bazel("build", "--noslim_profile", f"--profile={profile}", CASES[case]["target"]).stderr
        wall = time.monotonic() - start
        drain, left = wait_for_deletion(bazel, output_base, server_log, f"{case}, after the measured build")
        cpu = machine_cpu() - cpu
    outputs = {
        name: digest
        for name, digest in snapshot(output_base / "execroot" / "_main" / "bazel-out").items()
        # Bazel's own files: numbered logs of actions and the time of the build.
        if not name.startswith("_tmp") and not name.endswith("-status.txt")
    }
    return {
        "wall_s": wall,
        **spans(profile),
        "drain_s": drain,
        "cpu_s": cpu,
        "disk_gb": disk.gigabytes(),
        "left": left_before + left,
        "sandboxed": sandboxed(log),
        "copied": server_log.read_text(encoding="utf-8", errors="replace").count("could not be hardlinked"),
        "outputs": outputs,
    }


def validate(runs):
    """Raises if the two sides did not do the same work through the sandbox."""
    counts = {run["sandboxed"] for side in runs.values() for run in side}
    if len(counts) != 1 or 0 in counts:
        raise Invalid(f"numbers of actions in the sandbox of hard links: {sorted(counts)}")
    copied = sum(run["copied"] for side in runs.values() for run in side)
    if copied:
        raise Invalid(f"{copied} files were copied instead of linked")


def compare_outputs(base, fix):
    """Returns the outputs that the unpatched builds disagree on, and other differences."""
    unstable = {name for run in base[1:] for name in changed(base[0], run)}
    different = {name for run in fix for name in changed(base[0], run)} - unstable
    return sorted(unstable), sorted(different)


def median(runs, key):
    return statistics.median(run[key] for run in runs)


def staging(run):
    return run["create_s"] + run["delete_s"]


def judge(base, fix, different, touched):
    """Applies the stop rule, returns the figures and the reasons to fail."""
    before, after = (statistics.median(map(staging, side)) for side in (base, fix))
    saved = 1 - after / before if before else 0
    gains = [1 - after["wall_s"] / before["wall_s"] for before, after in zip(base, fix)]
    gain = statistics.median(gains)
    better = sum(g > 0 for g in gains)
    figures = (f"staging {saved:+.1%} less, wall time {gain:+.1%} less (median of pairs), "
               f"{better} of {len(gains)} pairs faster")
    reasons = []
    if saved < 0.4:
        reasons.append("staging fell by less than 40%")
    if gain < -0.03:
        reasons.append("the wall time grew by more than 3%")
    if different:
        reasons.append(f"{len(different)} outputs differ: {', '.join(different[:10])}")
    if touched:
        reasons.append("builds changed sources: " + "; ".join(touched[:10]))
    return figures, reasons


def report(case, runs, touched):
    base, fix = runs["base"], runs["fix"]
    unstable, different = compare_outputs(
        [run["outputs"] for run in base], [run["outputs"] for run in fix])
    figures, reasons = judge(base, fix, different, touched)
    left = [sum(run["left"] for run in side) for side in (base, fix)]
    if any(left):
        reasons.append(f"sandboxes that were not deleted: {left[0]} without the change, {left[1]} with it")
    lines = [f"## {case}: {'FAIL' if reasons else 'PASS'}", "", figures, ""]
    lines += [f"- {reason}" for reason in reasons]
    lines += ["", "| median | base | fix |", "|---|---|---|"]
    lines += [f"| {label} | {median(base, key):.2f} | {median(fix, key):.2f} |"
              for key, label in LABELS.items()]
    lines += ["", "Wall time of each pair, s: " +
              ", ".join(f"{b['wall_s']:.1f} / {f['wall_s']:.1f}" for b, f in zip(base, fix))]
    lines += ["", f"{base[0]['sandboxed']} actions in the sandbox of hard links, "
              f"{len(base[0]['outputs'])} output paths compared, {len(unstable)} of them ignored since "
              f"they also differ between builds without the change: {', '.join(unstable[:20]) or 'none'}", ""]
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("base")
    parser.add_argument("fix")
    parser.add_argument("output_base", type=pathlib.Path)
    parser.add_argument("--pairs", type=int, default=5)
    parser.add_argument("--cases", type=lambda names: names.split(","), default=list(CASES))
    args = parser.parse_args()
    output_base = args.output_base.resolve()
    workspace = output_base.with_name(output_base.name + "-workspace")
    shutil.copytree(HERE / "workspace", workspace)
    write_sources(workspace)
    sides = [Bazel("base", args.base, workspace, output_base), Bazel("fix", args.fix, workspace, output_base)]

    for side in sides:
        side("build", "--nobuild", "//...", tries=5)
        side("shutdown")
    sources = source_state(workspace, output_base)
    check_cases(sides[0], output_base, args.cases)
    for side in sides:
        check_staging(side, output_base, linked=side.name == "fix")

    for case in args.cases:
        runs = collections.defaultdict(list)
        touched = []
        # The first pair fills the caches of the system and is not counted.
        for pair in range(args.pairs + 1):
            for side in sides if pair % 2 else sides[::-1]:
                run = measure(side, case, output_base, output_base.with_name("profile.gz"))
                after = source_state(workspace, output_base)
                touched += [f"{side.name}: {name}" for name in changed(sources, after)]
                sources = after
                print(json.dumps({"case": case, "pair": pair, "bazel": side.name, "counted": pair > 0,
                                  **{key: value for key, value in run.items() if key != "outputs"}}), flush=True)
                if pair:
                    runs[side.name].append(run)
        validate(runs)
        text = report(case, runs, touched)
        print(text, flush=True)
        with open("summary.md", "a", encoding="utf-8") as file:
            file.write(text + "\n")
    sides[0]("shutdown")


if __name__ == "__main__":
    try:
        main()
    except Invalid as error:
        sys.exit(f"invalid measurement: {error}")
    except BuildFailed as error:
        sys.exit(f"build failed: {error}")
