"""Runs bazel test with and without --output_groups on a tree of which only a part is tested."""

import re

import perf

bench = perf.Benchmark(__doc__)
LIBRARIES = bench.size(200, 6)
TESTED = bench.size(20, 2)
CLASSES = 5
LAYER = bench.size(40, 3)

bench.write("MODULE.bazel", 'module(name = "tests_and_reports")\n'
            'bazel_dep(name = "rules_java", version = "10.0.0")\n')
bench.write("BUILD.bazel", "")
bench.write("defs.bzl", '''
def _report_impl(target, ctx):
    report = ctx.actions.declare_file(ctx.label.name + ".report")
    srcs = [src for attr in getattr(ctx.rule.attr, "srcs", []) for src in attr.files.to_list()]
    ctx.actions.run_shell(
        outputs = [report],
        inputs = srcs,
        command = "out=$1; shift; grep -c TODO /dev/null $@ > $out || true",
        arguments = [report.path] + [src.path for src in srcs],
        mnemonic = "Report",
    )
    return [OutputGroupInfo(reports = depset([report]))]

report = aspect(implementation = _report_impl)

def _uses_test_impl(ctx):
    test = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(test, "#!/bin/sh\\ntest -s %s\\n" % ctx.file.library.short_path, is_executable = True)
    return [DefaultInfo(executable = test, runfiles = ctx.runfiles([ctx.file.library]))]

uses_test = rule(
    implementation = _uses_test_impl,
    test = True,
    attrs = {"library": attr.label(allow_single_file = [".jar"])},
)
''')
for i in range(LIBRARIES):
    package = f"java/pkg{i}"
    deps = [d for d in (i - LAYER, i - LAYER - 3, i - LAYER - 7) if d >= 0]
    for number in range(CLASSES):
        bench.write_java(f"{package}/Class{number}.java", [f"pkg{d}.Class0.value0()" for d in deps])
    test = 'uses_test(name = "test", size = "small", library = ":library")\n' if i < TESTED else ""
    bench.write(f"{package}/BUILD.bazel", f'''load("@rules_java//java:java_library.bzl", "java_library")
load("//:defs.bzl", "uses_test")

java_library(
    name = "library",
    srcs = glob(["*.java"]),
    visibility = ["//visibility:public"],
    deps = {[f"//java/pkg{d}:library" for d in deps]},
)

{test}''')


def run_tests(*flags):
    command = ["test", "--color=no", "--curses=no", "--noshow_progress", "--test_summary=none",
               "--show_result=0", "--java_runtime_version=remotejdk_21", "--worker_quit_after_build",
               *flags, "//java/..."]

    def run(bazel):
        bazel("clean")
        bazel.analyze(*command)
        result, log = bazel.warm(*command)
        output = bench.workspace / "bazel-bin/java"
        reports = len(list(output.glob("*/library.report")))
        logs = len(list((bench.workspace / "bazel-testlogs/java").glob("*/test/test.log")))
        if (reports, logs) != (LIBRARIES if flags else 0, TESTED):
            raise SystemExit(f"{reports} reports and {logs} test logs were written")
        processes = re.search(r"([\d,]+) process(?:es)?:", log)[1]
        return {**result, "jars": len(list(output.glob("*/liblibrary.jar"))),
                "processes": int(processes.replace(",", ""))}
    return run


bench.case(f"{TESTED} of {LIBRARIES} Java libraries tested, reports of all",
           run_tests("--aspects=//:defs.bzl%report", "--output_groups=reports"), "jars")
bench.case(f"{TESTED} of {LIBRARIES} Java libraries tested, no --output_groups", run_tests())
bench.finish({"jars": "libraries compiled", "processes": "actions and tests"},
             {key: perf.LABELS[key] for key in ("wall_s", "server_cpu_s", "program_cpu_s")})
