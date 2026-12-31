#!/usr/bin/env python3
"""Decides whether worker sandboxes should be tracked in memory by default.

Every action has a parameter file of its own, and the timed worker only writes its output.
Prints VERDICT PASS or VERDICT DROP. Without a complete measurement it fails with NO VERDICT.
"""

import argparse
import collections
import gzip
import json
import math
import pathlib
import statistics
import sys
import time

import pairs

WORKERS = 4
PAIRS = 10
WARM_UP = 4
FLAG = "--experimental_worker_sandbox_inmemory_tracking"
Case = collections.namedtuple("Case", "shared directories actions own own_with_shared")
SHARED = "1000 shared inputs in 50 directories"
ONE_DIRECTORY = "1000 shared inputs in the directory of each action's own input"
LINT = "like Lint: 25 own and 1000 shared inputs in 120 directories"
PLAN = "like Plan: 60 own and 20 shared inputs in 10 directories"
CASES = {
    "100 shared inputs in 10 directories": Case(100, 10, 1000, 0, False),
    SHARED: Case(1000, 50, 400, 0, False),
    "5000 shared inputs in 200 directories": Case(5000, 200, 300, 0, False),
    ONE_DIRECTORY: Case(1000, 1, 400, 1, True),
    "200 own inputs, none shared": Case(0, 1, 300, 200, False),
    LINT: Case(1000, 120, 1000, 25, False),
    PLAN: Case(20, 10, 1000, 60, False),
}
LABELS = {
    "prepare_ms": "prepare one sandbox, median of the build, ms",
    "prepare_p99_ms": "prepare one sandbox, p99 of the build, ms",
    "prepare_sum_ms": "prepare all sandboxes, sum of the build, ms",
    "server_cpu_s": "server CPU, s",
    "wall_s": "wall time, s",
}

BENCH_BZL = '''
def _work_impl(ctx):
    outs = []
    own = ctx.files.own
    per_action = len(own) // ctx.attr.count
    shared = depset(ctx.files.shared)
    for i in range(ctx.attr.count):
        out = ctx.actions.declare_file("%s/out/%d" % (ctx.label.name, i))
        params = ctx.actions.declare_file("%s/params/%d" % (ctx.label.name, i))
        ctx.actions.write(params, out.path)
        ctx.actions.run(
            outputs = [out],
            inputs = depset([params, ctx.file.nonce] + own[i * per_action:(i + 1) * per_action], transitive = [shared]),
            executable = ctx.executable._worker,
            arguments = ["@" + params.path],
            mnemonic = "BenchWork",
            env = {"PATH": "/usr/bin:/bin", "CHECK": "1" if ctx.attr.check else ""},
            execution_requirements = {"supports-workers": "1", "requires-worker-protocol": "json"},
        )
        outs.append(out)
    return [DefaultInfo(files = depset(outs))]

work = rule(
    implementation = _work_impl,
    attrs = {
        "check": attr.bool(),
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
import os
import sys


def problems(wanted):
    found = set()
    for directory, directories, files in os.walk("."):
        links = [d for d in directories if os.path.islink(os.path.join(directory, d))]
        found.update(os.path.normpath(os.path.join(directory, name)) for name in files + links)
    result = [f"left over: {path}" for path in sorted(found - wanted - {"worker.py"})]
    result += [f"missing: {path}" for path in sorted(wanted - found)]
    for path in sorted(found & wanted):
        try:
            with open(path) as f:
                content = f.read()
        except OSError as e:
            result.append(f"unreadable: {path}: {e.strerror}")
            continue
        if ("/shared/" in path or "/own/" in path) and content != path:
            result.append(f"stale: {path} has the content of {content[:200]}")
    return result


for line in sys.stdin:
    request = json.loads(line)
    result = "done"
    if os.environ.get("CHECK"):
        result = json.dumps(problems({i["path"] for i in request["inputs"]}))
    with open(request["arguments"][0], "w") as f:
        f.write(result)
    print(json.dumps({"exitCode": 0, "requestId": request.get("requestId", 0)}), flush=True)
'''


class NoVerdict(Exception):
    pass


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
            path = f"shared/d{i % case.directories}/f{i}"
            write(package / path, f"case{number}/{path}")
        for action in range(case.actions):
            for i in range(case.own):
                directory = "shared/d0" if case.own_with_shared else f"own/a{action:04}/d{i % 10}"
                path = f"{directory}/own-{action:04}-{i:04}"
                write(package / path, f"case{number}/{path}")
        write(package / "nonce", "")
        write(package / "BUILD.bazel", f'''load("//:bench.bzl", "work")

[work(
    name = name,
    check = name == "check",
    count = {case.actions},
    nonce = "nonce",
    own = glob(["**/own-*"], allow_empty = True),
    shared = glob(["shared/*/f*"], allow_empty = True),
) for name in ["work", "check"]]
''')


def new_nonce(workspace, number):
    (workspace / f"case{number}" / "nonce").write_text(str(time.time_ns()))


def flags(number, profile, target="work"):
    return [
        f"//case{number}:{target}", "--worker_sandboxing", "--spawn_strategy=worker",
        f"--jobs={WORKERS}", f"--local_resources=cpu={WORKERS}",
        f"--worker_max_instances={WORKERS}", "--noslim_profile", f"--profile={profile}",
    ]


def events(profile):
    with gzip.open(profile, "rt") as lines:
        for line in lines:
            line = line.strip().rstrip(",")
            if line.startswith("{") and line.endswith("}"):
                yield json.loads(line)


def p99(durations):
    return sorted(durations)[math.ceil(0.99 * len(durations)) - 1]


def measure(bazel, workspace, number, profile, actions, durations):
    new_nonce(workspace, number)
    started = time.monotonic()
    result, _ = bazel.timed((lambda: None, flags(number, profile)))
    prepare = [event["dur"] / 1000 for event in events(profile)
               if event["name"] == "workerExecRoot.createFileSystem"]
    if len(prepare) != actions:
        raise NoVerdict(f"{len(prepare)} prepared sandboxes for {actions} actions")
    durations[bazel.name].append(prepare)
    return {**result, "started": round(started, 3), "prepare_ms": statistics.median(prepare),
            "prepare_p99_ms": p99(prepare), "prepare_sum_ms": round(sum(prepare), 3)}


def count_calls(bazel, workspace, number, profile, actions, *extra):
    new_nonce(workspace, number)
    bazel.build(*flags(number, profile), "--record_full_profiler_data", *extra)
    kinds = {"VFS readdir": 0, "VFS readlink": 0, "VFS stat": 0}
    for event in events(profile):
        if event.get("cat") in kinds and "/bazel-workers/" in event["name"]:
            kinds[event["cat"]] += 1
    return {f"{kind} in the sandbox, per request": round(count / actions, 1)
            for kind, count in kinds.items()}


def check_inputs(bazel, workspace, number, profile, actions):
    """Returns the wrong inputs that the workers saw."""
    new_nonce(workspace, number)
    bazel.build(*flags(number, profile, "check"))
    out = pathlib.Path(bazel("info", "bazel-bin").stdout.strip(), f"case{number}/check/out")
    return [f"request {i}: {problem}" for i in range(actions)
            for problem in json.loads((out / str(i)).read_text())]


def check_only_default_differs(sides, workspace, profile):
    """Gives each binary the other one's default and expects the other one's file system calls."""
    number, case = list(CASES).index(SHARED), CASES[SHARED]
    calls = {}
    for bazel, value in zip(sides, ("BenchWork", "false")):
        for name, extra in (("default", []), ("other", [f"{FLAG}={value}"])):
            for _ in range(2):
                calls[bazel.name, name] = count_calls(
                    bazel, workspace, number, profile, case.actions, *extra)
    require_same_calls(calls)


def require_same_calls(calls):
    for key, count in calls.items():
        print(json.dumps({"flag control": key, **count}), flush=True)
    for one, two in ((("base", "default"), ("fix", "other")), (("fix", "default"), ("base", "other"))):
        for kind, count in calls[one].items():
            if abs(count - calls[two][kind]) > max(1, 0.05 * count):
                raise NoVerdict(f"{kind}: {count} for {one}, {calls[two][kind]} for {two}")
    readlink = "VFS readlink in the sandbox, per request"
    if calls["base", "default"][readlink] < 10 * max(1, calls["fix", "default"][readlink]):
        raise NoVerdict("the default does not decide whether the sandbox is tracked")


def require_complete(results, wrong):
    for case in CASES:
        for side in ("base", "fix"):
            if wrong.get(case, {}).get(side) is None:
                raise NoVerdict(f"{case}: the inputs were not checked with {side}")
            runs = results.get(case, {}).get(side, [])
            if len(runs) != PAIRS:
                raise NoVerdict(f"{case}: {len(runs)} of {PAIRS} runs with {side}")
            for run in runs:
                for key in ("started", *LABELS):
                    value = run.get(key)
                    if not isinstance(value, (int, float)) or not 0 < value < math.inf:
                        raise NoVerdict(f"{case}: {key} is {value} with {side}")
        first = [base["started"] < fix["started"]
                 for base, fix in zip(results[case]["base"], results[case]["fix"])]
        if any(one == two for one, two in zip(first, first[1:])):
            raise NoVerdict(f"{case}: the order inside the pairs does not alternate")


def slower_and_lower(results, case, key):
    base, fix = ([run[key] for run in results[case][side]] for side in ("base", "fix"))
    return (sum(f > b for b, f in zip(base, fix)), sum(f < b for b, f in zip(base, fix)),
            statistics.median(base), statistics.median(fix))


def verdict(results, wrong):
    """Returns the reasons to drop the change, by the rule that was fixed before the run."""
    require_complete(results, wrong)
    if any(wrong[case]["base"] for case in CASES):
        raise NoVerdict(f"base has wrong inputs: {[wrong[case]['base'][:3] for case in CASES]}")
    reasons = []

    def condition(number, drop, text):
        print(f"CONDITION {number} {'DROP' if drop else 'ok'}: {text}")
        if drop:
            reasons.append(f"condition {number}: {text}")

    seen = [problem for case in CASES for problem in wrong[case]["fix"]]
    condition(1, seen, f"{len(seen)} stale, missing or left over inputs"
              + "".join(f"; {problem}" for problem in seen[:3]))
    key = "prepare_ms"
    _, lower, base, fix = slower_and_lower(results, SHARED, key)
    condition(2, lower < 9, f"{SHARED}: median {base:.3f} to {fix:.3f} ms, "
              f"lower in {lower} of {PAIRS} pairs, at least 9 needed")
    slower, _, base, fix = slower_and_lower(results, LINT, key)
    condition(3, slower >= 8, f"{LINT}: median {base:.3f} to {fix:.3f} ms, "
              f"slower in {slower} of {PAIRS} pairs, 8 or more drop it")
    _, _, base, fix = slower_and_lower(results, ONE_DIRECTORY, key)
    condition(4, fix > 1.1 * base, f"{ONE_DIRECTORY}: median {base:.3f} to {fix:.3f} ms, "
              f"{100 * (fix / base - 1):+.1f}%, more than +10% drops it")
    for key in ("prepare_sum_ms", "wall_s"):
        _, lower, _, _ = slower_and_lower(results, SHARED, key)
        slower, _, _, _ = slower_and_lower(results, LINT, key)
        _, _, base, fix = slower_and_lower(results, ONE_DIRECTORY, key)
        print(f"NOTE not part of the verdict, conditions 2 to 4 with {key}: lower in {lower}, "
              f"slower in {slower}, {100 * (fix / base - 1):+.1f}%")
    return reasons


def print_pooled(durations):
    print("\n| Case | p99 of all requests, ms: base | fix | requests above it |"
          "\n| --- | --- | --- | --- |")
    for case, sides in durations.items():
        pooled = [[d for build in sides[name][-PAIRS:] for d in build] for name in ("base", "fix")]
        above = len(pooled[0]) - math.ceil(0.99 * len(pooled[0]))
        print(f"| {case} | {p99(pooled[0]):.3f} | {p99(pooled[1]):.3f} | {above} |")


def run(args):
    out = args.out.resolve()
    workspace = out / "workspace"
    generate(workspace)
    sides = [pairs.Bazel(name, binary, workspace, out)
             for name, binary in (("base", args.base), ("fix", args.fix))]
    profile = out / "profile.gz"
    results, counts, wrong, durations = {}, {}, {}, {}
    try:
        for number, (name, case) in enumerate(CASES.items()):
            durations[name] = {bazel.name: [] for bazel in sides}
            results[name] = pairs.run_pairs(
                name, sides,
                lambda bazel: measure(
                    bazel, workspace, number, profile, case.actions, durations[name]),
                PAIRS, WARM_UP)
            counts[name] = {bazel.name: count_calls(bazel, workspace, number, profile, case.actions)
                            for bazel in sides}
            wrong[name] = {bazel.name: check_inputs(bazel, workspace, number, profile, case.actions)
                           for bazel in sides}
            print(json.dumps({"case": name, "counts": counts[name], "wrong inputs": {
                side: len(problems) for side, problems in wrong[name].items()}}), flush=True)
        pairs.print_table(results, counts, LABELS)
        print_pooled(durations)
        check_only_default_differs(sides, workspace, profile)
    finally:
        for bazel in sides:
            bazel("shutdown")
    return verdict(results, wrong)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base")
    parser.add_argument("fix")
    parser.add_argument("out", type=pathlib.Path)
    try:
        reasons = run(parser.parse_args())
    except NoVerdict as e:
        sys.exit(f"NO VERDICT: {e}")
    print(f"VERDICT DROP {' | '.join(reasons)}" if reasons else "VERDICT PASS")


if __name__ == "__main__":
    main()
