"""Runs tests while the build still has actions to run."""

import perf

bench = perf.Benchmark(__doc__)
STEP_SECONDS = 0.5
TEST_SECONDS = 1

bench.write("MODULE.bazel", 'module(name = "tests_and_actions")\n')
bench.write("BUILD.bazel", 'exports_files(["work.py"])\n')
bench.write("work.py", '''import sys, time
start = time.time()
while time.process_time() < float(sys.argv[1]):
    pass
print("ran from", start, "to", time.time())
''')
bench.write("defs.bzl", f'''
def _step_impl(ctx):
    out = ctx.actions.declare_file(ctx.label.name + ".out")
    ctx.actions.run_shell(
        outputs = [out],
        inputs = ctx.files.deps + [ctx.file._work],
        command = "python3 $1 {STEP_SECONDS} > $2",
        arguments = [ctx.file._work.path, out.path],
        mnemonic = "Step",
        use_default_shell_env = True,
    )
    return [DefaultInfo(files = depset([out]))]

_ATTRS = {{
    "deps": attr.label_list(),
    "_work": attr.label(default = "//:work.py", allow_single_file = True),
}}

step = rule(implementation = _step_impl, attrs = _ATTRS)

def _work_impl(ctx):
    test = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(test, "#!/bin/sh\\nexec python3 work.py {TEST_SECONDS}\\n", is_executable = True)
    runfiles = ctx.runfiles(ctx.files.deps + [ctx.file._work])
    return [DefaultInfo(executable = test, runfiles = runfiles)]

work_test = rule(implementation = _work_impl, attrs = _ATTRS, test = True)
''')


def package(name, chain, steps, tests, tests_per_link):
    lines = ['load("//:defs.bzl", "step", "work_test")']
    for i in range(chain):
        lines.append(f'step(name = "link{i}", deps = {[f"link{i - 1}"] if i else []})')
        lines += [f'work_test(name = "link{i}_{t}_test", size = "small", deps = ["link{i}"])'
                  for t in range(tests_per_link)]
    lines += [f'step(name = "step{i}")' for i in range(steps)]
    lines += [f'work_test(name = "early{i}_test", size = "small")' for i in range(tests)]
    bench.write(f"{name}/BUILD.bazel", "\n".join(lines) + "\n")


def times(paths):
    found = [line.split() for path in paths for line in path.read_text().splitlines()
             if line.startswith("ran from ")]
    return [(float(words[2]), float(words[4])) for words in found]


def measure(name, steps, tests, *flags):
    def run(bazel):
        command = ["test", "--color=no", "--curses=no", "--noshow_progress", "--test_summary=none",
                   *flags, f"//{name}:all"]
        bazel("clean")
        bazel.analyze(*command)
        result, _ = bazel.warm(*command)
        ran = times((bench.workspace / "bazel-bin" / name).glob("*.out"))
        tested = times((bench.workspace / "bazel-testlogs" / name).glob("*/test.log"))
        if (len(ran), len(tested)) != (steps, tests):
            raise SystemExit(f"{len(ran)} actions and {len(tested)} tests ran")
        start = min(begin for begin, _ in ran + tested)
        return {**result,
                "last_step_s": round(max(end for _, end in ran) - start, 3),
                "first_test_s": round(min(end for _, end in tested) - start, 3)}
    return run


CHAIN = bench.size(10, 2)
EARLY = bench.size(32, 8)
STEPS = bench.size(32, 8)
MIXED = bench.size(24, 8)
MANY_JOBS = "--jobs=100"
package("early", CHAIN, 0, EARLY, 0)
package("layers", CHAIN, 0, 0, 4)
package("wide", 0, STEPS, MIXED, 0)

bench.case(f"{EARLY} tests ready at the start and a chain of {CHAIN} actions, {MANY_JOBS}",
           measure("early", CHAIN, EARLY, MANY_JOBS), "last_step_s")
bench.case(f"chain of {CHAIN} actions with 4 tests for each, {MANY_JOBS}",
           measure("layers", CHAIN, 4 * CHAIN, MANY_JOBS))
bench.case(f"{STEPS} separate actions and {MIXED} tests, {MANY_JOBS}",
           measure("wide", STEPS, MIXED, MANY_JOBS))
bench.case(f"{EARLY} tests ready at the start and a chain of {CHAIN} actions, default --jobs",
           measure("early", CHAIN, EARLY))
bench.finish({}, {
    **{key: perf.LABELS[key] for key in ("wall_s", "server_cpu_s", "program_cpu_s")},
    "last_step_s": "last build action done after, s",
    "first_test_s": "first test done after, s",
})
