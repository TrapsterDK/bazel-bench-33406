"""Builds path mapped actions whose results are all in the disk cache."""

import re

import perf

bench = perf.Benchmark(__doc__, 15, gc_log=True)
LIBRARIES = bench.size(600, 12)
LAYER = bench.size(40, 4)
ACTIONS = bench.size(1000, 10)
SOURCES = 300

bench.write("MODULE.bazel", 'module(name = "path_mapping")\n'
            'bazel_dep(name = "rules_java", version = "10.0.0")\n')
for i in range(LIBRARIES):
    deps = [d for d in (i - LAYER, i - LAYER - 3, i - LAYER - 7) if d >= 0]
    calls = "".join(f" + pkg{d}.Lib{d}.value()" for d in deps)
    bench.write(f"java/pkg{i}/Lib{i}.java", f"package pkg{i};\n\npublic final class Lib{i} {{\n"
                f"  public static int value() {{\n    return {i}{calls};\n  }}\n}}\n")
    bench.write(f"java/pkg{i}/BUILD.bazel", 'load("@rules_java//java:java_library.bzl", "java_library")\n\n'
                f'java_library(name = "pkg{i}", srcs = ["Lib{i}.java"], visibility = ["//visibility:public"], '
                f'deps = {[f"//java/pkg{d}" for d in deps]})\n')
bench.write("main/mapped.bzl", '''
def _impl(ctx):
    outs = []
    for i in range(ctx.attr.actions):
        out = ctx.actions.declare_file("%s_%d.out" % (ctx.label.name, i))
        args = ctx.actions.args()
        args.add(out)
        ctx.actions.run_shell(
            outputs = [out],
            inputs = ctx.files.srcs,
            command = "echo $1 > $1",
            arguments = [args],
            mnemonic = "Mapped",
            execution_requirements = {"supports-path-mapping": "1"},
        )
        outs.append(out)
    return [DefaultInfo(files = depset(outs))]

mapped = rule(
    implementation = _impl,
    attrs = {"actions": attr.int(), "srcs": attr.label_list(allow_files = True)},
)
''')
bench.write("main/BUILD.bazel", 'load(":mapped.bzl", "mapped")\n\n'
            f'mapped(name = "mapped", srcs = glob(["src/**"]), actions = {ACTIONS})\n')
for i in range(SOURCES):
    bench.write(f"main/src/d{i % 20}/s{i}.txt", f"{i}\n")

primed = set()


def measure(target, spawns):
    command = ["build", "--color=no", "--curses=no", "--noshow_progress", "--show_result=0",
               "--experimental_output_paths=strip", "--java_runtime_version=remotejdk_21",
               f"--disk_cache={bench.out / 'cache'}", target]

    def run(bazel):
        if (bazel.name, target) not in primed:
            bazel(*command)
            primed.add((bazel.name, target))
        bazel("clean")
        bazel(*command, "--nobuild")
        collections = bazel.collections()
        result, output = bazel.warm(*command)
        keys = bazel.instances("MerkleTreeComputer$ExternalSubtreeKey")
        allocated = bazel.allocated_mb(collections)
        hits = re.search(r"([\d,]+) disk cache hit", output)
        if not hits or int(hits[1].replace(",", "")) < spawns:
            raise SystemExit(f"fewer than {spawns} disk cache hits:\n{output[-3000:]}")
        if target.startswith("//main"):
            written = (bench.workspace / "bazel-bin/main/mapped_0.out").read_text()
            if not written.startswith("bazel-out/cfg/"):
                raise SystemExit(f"the action was not path mapped, it wrote {written}")
        return {**result, "allocated_mb": allocated, "keys": keys}
    return run


bench.case(f"{LIBRARIES} java_library targets", measure("//java/...", LIBRARIES * 3 // 2), "keys")
bench.case(f"{ACTIONS} actions with {SOURCES} sources of the main repo",
           measure("//main:mapped", ACTIONS))
bench.finish({"keys": "lookups of external subtrees left in the heap"}, {
    "wall_s": perf.LABELS["wall_s"],
    "server_cpu_s": perf.LABELS["server_cpu_s"],
    "allocated_mb": "memory allocated by the server, MB",
})
