"""Loads and analyzes many packages in a new server while repo rules run programs."""

import time

import perf

bench = perf.Benchmark(__doc__)
REPOS = bench.size(16, 8)
PACKAGES = bench.size(480, 16)
TARGETS = 10
SECONDS = bench.size(3, 1)

bench.write("MODULE.bazel", 'module(name = "repo_programs")\n'
            'program_repo = use_repo_rule("//:repo.bzl", "program_repo")\n'
            + "".join(f'program_repo(name = "tool_{i}")\n' for i in range(REPOS)))
bench.write("BUILD.bazel", "")
bench.write("repo.bzl", f'''
PROGRAMS = {{
    "wait": [["sleep", "{SECONDS}"]],
    "cpu": [["python3", "-c", "import time\\nwhile time.process_time() < {SECONDS / 2}: pass"]],
    "quick": [["uname", "-m"]] * 40,
    "none": [],
}}

def _impl(ctx):
    nonce = ctx.getenv("BENCH_NONCE")
    ctx.file("started-" + nonce)
    for program in PROGRAMS[ctx.getenv("BENCH_PROGRAMS")]:
        result = ctx.execute(program)
        if result.return_code:
            fail(result.stderr)
    fetches = [p for p in ctx.path("..").readdir(watch = "no") if p.get_child("started-" + nonce).exists]
    ctx.file("fetches", str(len(fetches)))
    ctx.file("BUILD.bazel", 'filegroup(name = "tool", srcs = ["fetches"], visibility = ["//visibility:public"])')

program_repo = repository_rule(implementation = _impl)
''')
bench.write("lib.bzl", '''
def _lib_impl(ctx):
    out = ctx.actions.declare_file(ctx.label.name + ".out")
    inputs = depset(ctx.files.srcs, transitive = [d[DefaultInfo].files for d in ctx.attr.deps])
    args = ctx.actions.args()
    args.add(out)
    args.add_all(inputs)
    ctx.actions.run_shell(outputs = [out], inputs = inputs, command = "echo > $1", arguments = [args])
    return [DefaultInfo(files = depset([out], transitive = [inputs]))]

lib = rule(
    implementation = _lib_impl,
    attrs = {"srcs": attr.label_list(allow_files = True), "deps": attr.label_list()},
)
''')
for package in range(PACKAGES):
    for source in range(20):
        bench.write(f"p{package:03}/s{source}.txt", "")
    deps = [f"//p{package - 1:03}:t{{}}"] if package % 10 else []
    tool = [f"@tool_{package * REPOS // PACKAGES}//:tool"] if package % (PACKAGES // REPOS) == 0 else []
    bench.write(f"p{package:03}/BUILD.bazel", 'load("//:lib.bzl", "lib")\n' + "".join(
        f'lib(name = "t{t}", srcs = glob(["*.txt"]), visibility = ["//visibility:public"], '
        f'deps = {[d.format(t) for d in deps] + (tool if t == 0 else [])!r})\n'
        for t in range(TARGETS)))


def measure(programs):
    def run(bazel):
        result, _ = bazel.cold(
            "build", "--nobuild", "--color=no", "--curses=no", "--noshow_progress",
            f"--repo_env=BENCH_NONCE={time.time_ns()}", f"--repo_env=BENCH_PROGRAMS={programs}",
            "//...")
        fetches = [int(p.read_text()) for p in bazel.output_base.glob("external/*tool_*/fetches")]
        if len(fetches) != REPOS:
            raise SystemExit(f"{len(fetches)} of {REPOS} repos were fetched")
        return {**result, "fetches": min(fetches)}
    return run


bench.case(f"{REPOS} repos, each waits {SECONDS} s for a program", measure("wait"), "fetches")
bench.case(f"{REPOS} repos, each program needs {SECONDS / 2} s of CPU", measure("cpu"), "fetches")
bench.case(f"{REPOS} repos with 40 quick programs each", measure("quick"))
bench.case(f"{REPOS} repos without programs", measure("none"))
bench.finish({"fetches": "repo fetches started when the first one ended"}, perf.LABELS)
