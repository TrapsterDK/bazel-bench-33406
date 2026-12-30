#!/usr/bin/env python3
"""Compares how often two Bazel binaries look for queued tasks with --experimental_async_execution.

one action    20 builds with one changed action each
chain         actions that run one after another, all inside the server
cache hits    actions that all come from a disk cache after bazel clean
"""

import argparse
import json
import pathlib
import time

import pairs

BUILDS = 20
CHAIN = 3000
CACHED = 8000

BENCH_BZL = '''
def _chain_impl(ctx):
    previous = ctx.file.nonce
    for i in range(ctx.attr.count):
        out = ctx.actions.declare_file("%s/%d" % (ctx.label.name, i))
        ctx.actions.expand_template(template = previous, output = out, substitutions = {})
        previous = out
    return [DefaultInfo(files = depset([previous]))]

chain = rule(
    implementation = _chain_impl,
    attrs = {"count": attr.int(), "nonce": attr.label(allow_single_file = True)},
)

def _cached_impl(ctx):
    outs = []
    for i in range(ctx.attr.count):
        out = ctx.actions.declare_file("%s/%d" % (ctx.label.name, i))
        ctx.actions.run(
            outputs = [out],
            executable = "/bin/sh",
            arguments = ["-c", 'echo "$0" > "$1"', str(i), out.path],
            mnemonic = "Cached",
        )
        outs.append(out)
    last = ctx.actions.declare_file(ctx.label.name + ".last")
    ctx.actions.run(
        outputs = [last],
        inputs = outs,
        executable = "/bin/sh",
        arguments = ["-c", 'echo done > "$0"', last.path],
        mnemonic = "Last",
    )
    return [DefaultInfo(files = depset([last]))]

cached = rule(implementation = _cached_impl, attrs = {"count": attr.int()})
'''


def generate(workspace):
    workspace.mkdir(parents=True)
    (workspace / "MODULE.bazel").write_text('module(name = "idle_scan")\n')
    (workspace / "bench.bzl").write_text(BENCH_BZL)
    (workspace / "nonce").write_text("")
    (workspace / "BUILD.bazel").write_text(f'''load(":bench.bzl", "cached", "chain")

chain(name = "one", count = 1, nonce = "nonce")

chain(name = "chain", count = {CHAIN}, nonce = "nonce")

cached(name = "cached", count = {CACHED})
''')


class Workload:
    def __init__(self, workspace, cache):
        self.workspace = workspace
        self.flags = [
            "--experimental_async_execution", "--spawn_strategy=local", f"--disk_cache={cache}"]
        self.cases = {
            "one action, 20 builds": [(self.new_nonce, ["//:one", *self.flags])] * BUILDS,
            f"chain of {CHAIN} actions": [(self.new_nonce, ["//:chain", *self.flags])],
            f"{CACHED} cache hits": [(lambda: None, ["//:cached", *self.flags])],
        }

    def new_nonce(self):
        (self.workspace / "nonce").write_text(str(time.time_ns()))

    def measure(self, bazel, case):
        bazel("clean")
        for _, args in self.cases[case][:1]:
            bazel.build("--nobuild", *args)
        result, log = bazel.timed(*self.cases[case])
        if "//:cached" in self.cases[case][0][1] and f"{CACHED + 1} disk cache hit" not in log:
            raise SystemExit(f"not all actions came from the cache:\n{log}")
        return result


def read_counts(path):
    time.sleep(1)
    scans, visits = path.read_text().splitlines()[-1].split()
    return int(scans), int(visits)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for binary in ("base", "fix", "base_count", "fix_count"):
        parser.add_argument(binary)
    parser.add_argument("out", type=pathlib.Path)
    parser.add_argument("--pairs", type=int, default=12)
    parser.add_argument("--warm-up", type=int, default=6)
    args = parser.parse_args()
    out = args.out.resolve()
    workspace = out / "workspace"
    generate(workspace)
    workload = Workload(workspace, out / "cache")

    counts = {case: {} for case in workload.cases}
    for name, binary in (("base", args.base_count), ("fix", args.fix_count)):
        path = out / f"scans-{name}"
        bazel = pairs.Bazel(f"{name}-count", binary, workspace, out, [f"-Dscan.count={path}"])
        try:
            bazel.build("//:cached", *workload.flags)
            for case in workload.cases:
                workload.measure(bazel, case)
                scans, visits = read_counts(path)
                workload.measure(bazel, case)
                after_scans, after_visits = read_counts(path)
                counts[case][name] = {"scans": after_scans - scans,
                                      "queues visited": after_visits - visits}
                print(json.dumps({"case": case, "bazel": name, **counts[case][name]}), flush=True)
        finally:
            bazel("shutdown")

    sides = [pairs.Bazel(name, binary, workspace, out)
             for name, binary in (("base", args.base), ("fix", args.fix))]
    results = {}
    try:
        for case in workload.cases:
            results[case] = pairs.run_pairs(
                case, sides, lambda bazel: workload.measure(bazel, case), args.pairs, args.warm_up)
    finally:
        for bazel in sides:
            bazel("shutdown")
    pairs.print_table(results, counts, {"server_cpu_s": "server CPU, s", "wall_s": "wall time, s"})


if __name__ == "__main__":
    main()
