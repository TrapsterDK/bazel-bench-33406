"""Runs bazel coverage on many small tests with split post-processing."""

import re

import perf

bench = perf.Benchmark(__doc__)
TESTS = bench.size(300, 6)
MERGED = bench.size(40, 2)

bench.write("MODULE.bazel", 'module(name = "small_tests")\n')
bench.write("BUILD.bazel", "")
bench.write("test.bzl", '''
def _impl(ctx):
    test = ctx.actions.declare_file(ctx.label.name + ".sh")
    ctx.actions.write(test, "#!/bin/sh\\nexit 0\\n", is_executable = True)
    return [DefaultInfo(executable = test)]

small_test = rule(implementation = _impl, test = True)

merged_test = rule(
    implementation = _impl,
    test = True,
    attrs = {
        "_lcov_merger": attr.label(
            default = configuration_field(fragment = "coverage", name = "output_generator"),
            executable = True,
            cfg = config.exec(exec_group = "test"),
        ),
    },
    fragments = ["coverage"],
)
''')
for package, rule, count in (("small", "small_test", TESTS), ("merged", "merged_test", MERGED)):
    bench.write(f"{package}/BUILD.bazel", f'''load("//:test.bzl", "{rule}")

[{rule}(name = "test_%d" % i, size = "small") for i in range({count})]
''')

COVERAGE = [
    "coverage", "--color=no", "--curses=no", "--noshow_progress", "--test_summary=none",
    "--experimental_split_coverage_postprocessing", "--experimental_fetch_all_coverage_outputs",
]


def run_all(package):
    return lambda bazel, *flags: bazel.warm(
        *COVERAGE, "--nocache_test_results", f"//{package}:all", *flags)[0]


def from_cache(bazel, *flags):
    cache = bench.out / f"cache-{bazel.name}"
    command = [*COVERAGE, f"--disk_cache={cache}", "//small:all"]
    if not cache.exists():
        bazel(*command)
    bazel("clean")
    bazel.analyze(*command)
    result, log = bazel.warm(*command, *flags)
    hits = re.search(r"([\d,]+) disk cache hit", log)
    if not hits or int(hits[1].replace(",", "")) < TESTS:
        raise SystemExit(f"not all tests came from the cache:\n{log[-3000:]}")
    return result


def spawns(run):
    """Counts the post-processing spawns of one more run, cached ones included."""
    def count(bazel):
        path = bench.out / "spawns.json"
        run(bazel, f"--execution_log_json_file={path}")
        return {"spawns": len(re.findall(r'"name":\s*"IS_COVERAGE_SPAWN",\s*"value":\s*"1"', path.read_text()))}
    return count


for name, run, differs in (
        (f"{TESTS} tests without a coverage merger, all run", run_all("small"), "spawns"),
        (f"{TESTS} tests without a coverage merger, all from the disk cache", from_cache, "spawns"),
        (f"{MERGED} tests with a coverage merger, all run", run_all("merged"), None)):
    bench.case(name, run, differs, spawns(run))
bench.finish({"spawns": "post-processing spawns"}, {
    key: perf.LABELS[key] for key in ("wall_s", "server_cpu_s", "program_cpu_s")})
