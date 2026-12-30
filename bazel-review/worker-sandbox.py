#!/usr/bin/env python3
"""Compares how two Bazel binaries prepare the sandboxes of singleplex workers.

Every action has a parameter file of its own, and the worker only writes its output.
"""

import argparse
import collections
import gzip
import json
import pathlib
import statistics
import time

import pairs

WORKERS = 4
Case = collections.namedtuple("Case", "shared directories actions own own_with_shared")
CASES = {
    "100 shared inputs in 10 directories": Case(100, 10, 1000, 0, False),
    "1000 shared inputs in 50 directories": Case(1000, 50, 400, 0, False),
    "5000 shared inputs in 200 directories": Case(5000, 200, 300, 0, False),
    "1000 shared inputs in the directory of each action's own input": Case(1000, 1, 400, 1, True),
    "200 own inputs, none shared": Case(0, 1, 300, 200, False),
}

BENCH_BZL = '''
def _work_impl(ctx):
    outs = []
    own = ctx.files.own
    per_action = len(own) // ctx.attr.count
    shared = depset(ctx.files.shared)
    for i in range(ctx.attr.count):
        out = ctx.actions.declare_file("out/%d" % i)
        params = ctx.actions.declare_file("params/%d" % i)
        ctx.actions.write(params, out.path)
        ctx.actions.run(
            outputs = [out],
            inputs = depset([params, ctx.file.nonce] + own[i * per_action:(i + 1) * per_action], transitive = [shared]),
            executable = ctx.executable._worker,
            arguments = ["@" + params.path],
            mnemonic = "BenchWork",
            env = {"PATH": "/usr/bin:/bin"},
            execution_requirements = {"supports-workers": "1", "requires-worker-protocol": "json"},
        )
        outs.append(out)
    return [DefaultInfo(files = depset(outs))]

work = rule(
    implementation = _work_impl,
    attrs = {
        "count": attr.int(),
        "nonce": attr.label(allow_single_file = True),
        "own": attr.label_list(allow_files = True),
        "shared": attr.label_list(allow_files = True),
        "_worker": attr.label(default = "//:worker.py", allow_single_file = True, executable = True, cfg = "exec"),
    },
)
'''

WORKER = '''#!/usr/bin/env python3
import json
import sys

for line in sys.stdin:
    request = json.loads(line)
    with open(request["arguments"][0], "w") as f:
        f.write("done")
    print(json.dumps({"exitCode": 0, "requestId": request.get("requestId", 0)}), flush=True)
'''


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)


def generate(workspace):
    write(workspace / "MODULE.bazel", 'module(name = "worker_sandbox")\n')
    write(workspace / "BUILD.bazel", 'exports_files(["worker.py"])\n')
    write(workspace / "bench.bzl", BENCH_BZL)
    write(workspace / "worker.py", WORKER)
    (workspace / "worker.py").chmod(0o755)
    for number, case in enumerate(CASES.values()):
        package = workspace / f"case{number}"
        for i in range(case.shared):
            write(package / f"shared/d{i % case.directories}/f{i}", f"{i}\n")
        for action in range(case.actions):
            for i in range(case.own):
                directory = "shared/d0" if case.own_with_shared else f"own/a{action:04}/d{i % 10}"
                write(package / directory / f"own-{action:04}-{i:04}", f"{i}\n")
        write(package / "nonce", "")
        write(package / "BUILD.bazel", f'''load("//:bench.bzl", "work")

work(
    name = "work",
    count = {case.actions},
    nonce = "nonce",
    own = glob(["**/own-*"], allow_empty = True),
    shared = glob(["shared/*/f*"], allow_empty = True),
)
''')


def new_nonce(workspace, number):
    (workspace / f"case{number}" / "nonce").write_text(str(time.time_ns()))


def flags(number, profile):
    return [
        f"//case{number}:work", "--worker_sandboxing", "--spawn_strategy=worker",
        f"--jobs={WORKERS}", f"--local_resources=cpu={WORKERS}",
        f"--worker_max_instances={WORKERS}", "--noslim_profile", f"--profile={profile}",
    ]


def events(profile):
    with gzip.open(profile, "rt") as lines:
        for line in lines:
            line = line.strip().rstrip(",")
            if line.startswith("{") and line.endswith("}"):
                yield json.loads(line)


def measure(bazel, workspace, number, profile, actions):
    new_nonce(workspace, number)
    result, _ = bazel.timed((lambda: None, flags(number, profile)))
    prepare = [event["dur"] / 1000 for event in events(profile)
               if event["name"] == "workerExecRoot.createFileSystem"]
    if len(prepare) != actions:
        raise SystemExit(f"{len(prepare)} prepared sandboxes for {actions} actions")
    return {**result, "prepare_ms": round(statistics.median(prepare), 3)}


def count_calls(bazel, workspace, number, profile, actions):
    new_nonce(workspace, number)
    bazel.build(*flags(number, profile), "--record_full_profiler_data")
    kinds = {"VFS readdir": 0, "VFS readlink": 0, "VFS stat": 0}
    for event in events(profile):
        if event.get("cat") in kinds and "/bazel-workers/" in event["name"]:
            kinds[event["cat"]] += 1
    return {f"{kind} in the sandbox, per request": round(count / actions, 1)
            for kind, count in kinds.items()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base")
    parser.add_argument("fix")
    parser.add_argument("out", type=pathlib.Path)
    parser.add_argument("--pairs", type=int, default=10)
    parser.add_argument("--warm-up", type=int, default=4)
    args = parser.parse_args()
    out = args.out.resolve()
    workspace = out / "workspace"
    generate(workspace)
    sides = [pairs.Bazel(name, binary, workspace, out)
             for name, binary in (("base", args.base), ("fix", args.fix))]
    profile = out / "profile.gz"
    results, counts = {}, {}
    try:
        for number, (name, case) in enumerate(CASES.items()):
            results[name] = pairs.run_pairs(
                name, sides,
                lambda bazel: measure(bazel, workspace, number, profile, case.actions),
                args.pairs, args.warm_up)
            counts[name] = {bazel.name: count_calls(bazel, workspace, number, profile, case.actions)
                            for bazel in sides}
            print(json.dumps({"case": name, "counts": counts[name]}), flush=True)
    finally:
        for bazel in sides:
            bazel("shutdown")
    pairs.print_table(results, counts, {
        "prepare_ms": "prepare one sandbox, median of the build, ms",
        "server_cpu_s": "server CPU, s",
        "wall_s": "wall time, s",
    })


if __name__ == "__main__":
    main()
