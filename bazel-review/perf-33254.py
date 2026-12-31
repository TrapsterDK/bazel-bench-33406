"""Analyzes a repo in a new server, with and without tests that expect an analysis failure."""

import json

import perf

bench = perf.Benchmark(__doc__, 15)
LIBRARIES = bench.size(1500, 10)
SMALL = bench.size(100, 5)
TESTS = bench.size(20, 2)

bench.write("MODULE.bazel", 'module(name = "analysis_tests")\n'
            'bazel_dep(name = "bazel_skylib", version = "1.8.2")\n'
            'bazel_dep(name = "rules_java", version = "10.0.0")\n')
bench.write("BUILD.bazel", "")
bench.write("defs.bzl", '''
load("@bazel_skylib//lib:unittest.bzl", "analysistest", "asserts")

def _generated_impl(ctx):
    if ctx.attr.bad:
        fail("srcs must not be empty")
    out = ctx.actions.declare_file(ctx.label.name + ".txt")
    ctx.actions.run(outputs = [out], executable = ctx.executable.tool, arguments = [out.path])
    return [DefaultInfo(files = depset([out]))]

generated = rule(
    implementation = _generated_impl,
    attrs = {
        "bad": attr.bool(),
        "tool": attr.label(executable = True, cfg = "exec"),
    },
)

def _fails_test_impl(ctx):
    env = analysistest.begin(ctx)
    asserts.expect_failure(env, "srcs must not be empty")
    return analysistest.end(env)

fails_test = analysistest.make(_fails_test_impl, expect_failure = True)
''')
for tree, libraries, tests in (("large", LIBRARIES, TESTS), ("small", SMALL, TESTS), ("plain", LIBRARIES, 0)):
    for i in range(libraries):
        deps = [f"//{tree}/lib{d}" for d in (i // 2, i // 3, i // 5) if d < i]
        bench.write(f"{tree}/lib{i}/BUILD.bazel", f'''load("@rules_java//java:java_library.bzl", "java_library")

java_library(
    name = "lib{i}",
    srcs = ["Lib{i}.java"],
    visibility = ["//visibility:public"],
    deps = {sorted(set(deps))},
)
''')
        bench.write(f"{tree}/lib{i}/Lib{i}.java", f"package lib{i};\n\nfinal class Lib{i} {{}}\n")
    bench.write(f"{tree}/tool/BUILD.bazel", f'''load("@rules_java//java:java_binary.bzl", "java_binary")

java_binary(
    name = "tool",
    main_class = "Tool",
    visibility = ["//visibility:public"],
    runtime_deps = {[f"//{tree}/lib{i}" for i in range(libraries)]},
)
''')
    bench.write(f"{tree}/rules/BUILD.bazel", f'''load("//:defs.bzl", "fails_test", "generated")

[generated(name = "good%d" % i, tool = "//{tree}/tool") for i in range({TESTS})]

[generated(name = "bad%d" % i, bad = True, tags = ["manual"], tool = "//{tree}/tool") for i in range({tests})]

[fails_test(name = "fails%d_test" % i, target_under_test = ":bad%d" % i) for i in range({tests})]
''')


def analyze(tree):
    def run(bazel):
        events = bench.out / "events.json"
        result, _ = bazel.cold(
            "build", "--nobuild", "--color=no", "--curses=no", "--noshow_progress",
            "--java_runtime_version=remotejdk_21", f"--build_event_json_file={events}", f"//{tree}/rules/...")
        metrics = next(event["buildMetrics"] for event in map(json.loads, events.read_text().splitlines())
                       if "buildMetrics" in event)
        heap = bazel("info", "used-heap-size-after-gc").stdout.strip()
        return {**result, "heap_mb": int(heap.removesuffix("MB")),
                "targets": int(metrics["targetMetrics"]["targetsConfigured"])}
    return run


bench.case(f"{TESTS} analysis tests that expect a failure, tool with {LIBRARIES} libraries", analyze("large"),
           "targets")
bench.case(f"{TESTS} analysis tests that expect a failure, tool with {SMALL} libraries", analyze("small"),
           "targets")
bench.case(f"no analysis tests, tool with {LIBRARIES} libraries", analyze("plain"))
bench.finish({"targets": "configured targets"}, {
    "wall_s": perf.LABELS["wall_s"],
    "server_cpu_s": perf.LABELS["server_cpu_s"],
    "heap_mb": "heap after the analysis, MB",
    "peak_rss_mb": perf.LABELS["peak_rss_mb"],
})
