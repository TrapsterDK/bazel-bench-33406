"""Runs C++ compile actions for one CPU next to actions that need several CPUs."""

import json

import perf

bench = perf.Benchmark(__doc__)
CPUS = 4
FILES = bench.size(100, 12)
LARGE = bench.size(7, 2)
LATER = bench.size(24, 2)
FLAG = "--experimental_prevent_local_action_starvation"

bench.write("MODULE.bazel", 'module(name = "large_actions")\n')
bench.write("BUILD.bazel", "")
bench.write("defs.bzl", '''
def _object_impl(ctx):
    out = ctx.actions.declare_file(ctx.label.name + ".o")
    ctx.actions.run_shell(
        outputs = [out],
        inputs = ctx.files.src + ctx.files.hdrs,
        command = "g++ -std=c++17 -O1 -I$3 -c $1 -o $2",
        arguments = [ctx.file.src.path, out.path, ctx.bin_dir.path + "/" + ctx.label.package],
        mnemonic = "Compile",
        use_default_shell_env = True,
    )
    return [DefaultInfo(files = depset([out]))]

object = rule(
    implementation = _object_impl,
    attrs = {"src": attr.label(allow_single_file = True), "hdrs": attr.label_list(allow_files = True)},
)

def _three_cpus(_os, _inputs):
    return {"cpu": 3}

def _large_impl(ctx):
    out = ctx.actions.declare_file(ctx.label.name + ".h")
    ctx.actions.run_shell(
        outputs = [out],
        inputs = ctx.files.srcs,
        command = """
out=$1
shift
pids=
for src; do g++ -std=c++17 -O1 -c $src -o /dev/null & pids="$pids $!"; done
for pid in $pids; do wait $pid || exit 1; done
echo > $out
""",
        arguments = [out.path] + [src.path for src in ctx.files.srcs],
        mnemonic = "Large",
        resource_set = _three_cpus,
        use_default_shell_env = True,
    )
    return [DefaultInfo(files = depset([out]))]

large = rule(implementation = _large_impl, attrs = {"srcs": attr.label_list(allow_files = True)})
''')


def source(number, include=""):
    return f'''{include}
#include <algorithm>
#include <map>
#include <sstream>
#include <string>
#include <vector>

std::vector<std::string> split{number}(const std::string& text) {{
  std::map<std::string, int> counts;
  std::istringstream stream(text);
  for (std::string word; stream >> word;) counts[word]++;
  std::vector<std::string> words;
  for (const auto& [word, count] : counts) if (count > {number}) words.push_back(word);
  std::sort(words.rbegin(), words.rend());
  return words;
}}
'''


for package, large in (("several", LARGE), ("one", 1), ("small", 0)):
    rules = f'''load("//:defs.bzl", "large", "object")

[object(name = "file%d" % i, src = "file%d.cc" % i) for i in range({FILES})]

[large(name = "large%d" % i, srcs = ["large%d_%d.cc" % (i, part) for part in range(3)]) for i in range({large})]
'''
    for i in range(FILES):
        bench.write(f"{package}/file{i}.cc", source(i))
    for i in range(large):
        for part in range(3):
            bench.write(f"{package}/large{i}_{part}.cc", source(1000 + 3 * i + part))
    if package == "one":
        for i in range(LATER):
            bench.write(f"{package}/later{i}.cc", source(2000 + i, '#include "large0.h"'))
        rules += f'''
[object(name = "later%d" % i, src = "later%d.cc" % i, hdrs = [":large0"]) for i in range({LATER})]
'''
    bench.write(f"{package}/BUILD.bazel", rules)


def mean_wait(profile, large):
    """Returns how long the actions for 3 CPUs waited for resources, in seconds."""
    waits = [event["dur"] for event in json.loads(profile.read_text())["traceEvents"]
             if event["name"].startswith("Acquiring resources for: Large ")]
    return round(sum(waits) / large / 1e6, 3) if waits else 0


def compile_all(package, large, *flags, fix_flags=()):
    def run(bazel):
        profile = bench.out / "profile.json"
        command = ["build", "--color=no", "--curses=no", "--noshow_progress", "--show_result=0",
                   f"--profile={profile}", f"--local_resources=cpu={CPUS}", *flags]
        if bazel.name == "fix" and not bench.smoke:
            command += fix_flags
        command.append(f"//{package}/...")
        bazel("clean")
        bazel(*command, "--nobuild")
        return {**bazel.warm(*command)[0], "wait_s": mean_wait(profile, large)}
    return run


several = f"{FILES} compile actions and {LARGE} for 3 CPUs, flag on"
bench.case(several, compile_all("several", LARGE, "--jobs=16", fix_flags=[FLAG]))
waits = [[run["wait_s"] for run in bench.results[several][side]] for side in ("base", "fix")]
if sum(fix < base for base, fix in zip(*waits)) < 0.9 * bench.pairs:
    bench.problems.append(f"{several}: the waits are {waits[0]} s before and {waits[1]} s after")
bench.case(f"{FILES} compile actions and one for 3 CPUs that {LATER} more wait for, flag on",
           compile_all("one", 1, "--jobs=16", fix_flags=[FLAG]))
bench.case(f"{FILES} compile actions, flag on", compile_all("small", 0, "--jobs=16", fix_flags=[FLAG]))
bench.case(f"{FILES} compile actions, flag off, default --jobs", compile_all("small", 0))
bench.finish({}, {
    "wait_s": "mean wait of the actions for 3 CPUs, s",
    **{key: perf.LABELS[key] for key in ("wall_s", "server_cpu_s", "program_cpu_s")},
})
