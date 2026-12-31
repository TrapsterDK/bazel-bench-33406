"""Fetches a repo whose rule lists directories of the main repo, in a new server."""

import perf

bench = perf.Benchmark(__doc__, 15)
SIZES = {
    "large": bench.size(4000, 40),
    "medium": bench.size(500, 20),
}
SMALL_REPOS = bench.size(40, 4)
SMALL = 10

bench.write("MODULE.bazel", 'module(name = "listing_repos")\n'
            'listing_repo = use_repo_rule("//:repo.bzl", "listing_repo")\n'
            + "".join(f'listing_repo(name = "{name}", tree = "{name}")\n' for name in SIZES)
            + "".join(f'listing_repo(name = "small{i}", tree = "small/{i}")\n'
                      for i in range(SMALL_REPOS)))
bench.write("BUILD.bazel", "".join(
    f'filegroup(name = "{name}_repos", srcs = {srcs!r})\n' for name, srcs in {
        **{name: [f"@{name}"] for name in SIZES},
        "small": [f"@small{i}" for i in range(SMALL_REPOS)],
    }.items()))
bench.write("repo.bzl", '''
def _impl(ctx):
    names = []
    for directory in ctx.workspace_root.get_child(ctx.attr.tree).readdir():
        names += [file.basename for file in directory.readdir()]
    ctx.file("names", "\\n".join(names))
    ctx.file("BUILD.bazel", 'filegroup(name = "%s", srcs = ["names"], visibility = ["//visibility:public"])' %
                            ctx.original_name)

listing_repo = repository_rule(implementation = _impl, attrs = {"tree": attr.string()})
''')
trees = {**SIZES, **{f"small/{i}": SMALL for i in range(SMALL_REPOS)}}
for tree, directories in trees.items():
    for i in range(directories):
        for file in ("a.txt", "b.txt"):
            bench.write(f"{tree}/d{i:04}/{file}", "")

FLAGS = ["--nobuild", "--color=no", "--curses=no", "--noshow_progress"]


def names(bazel, name):
    return list(bazel.output_base.glob(f"external/*listing_repo+{name}*/names"))


def forget(bazel, name):
    for path in names(bazel, name):
        path.unlink()
    for marker in bazel.output_base.glob(f"external/@*listing_repo+{name}*.marker"):
        marker.unlink()


def check(bazel, name, repos, files):
    found = [len(path.read_text().splitlines()) for path in names(bazel, name)]
    if found != [files] * repos:
        raise SystemExit(f"{name}: the fetched repos list {found} files")


def measure(name, repos, files):
    def run(bazel):
        forget(bazel, name)
        result, _ = bazel.cold("build", *FLAGS, f"//:{name}_repos")
        check(bazel, name, repos, files)
        return result
    return run


def prefetches(name, repos, files):
    def count(bazel):
        forget(bazel, name)
        bazel("shutdown")
        found = bazel.samples(["SkyFunctionEnvironment.batchPrefetch"],
                              "build", *FLAGS, f"//:{name}_repos")
        check(bazel, name, repos, files)
        return found
    return count


for name, directories in SIZES.items():
    bench.case(f"1 repo that lists {directories} directories", measure(name, 1, 2 * directories),
               "samples" if name == "large" else None, prefetches(name, 1, 2 * directories))
bench.case(f"{SMALL_REPOS} repos that list {SMALL} directories each",
           measure("small", SMALL_REPOS, 2 * SMALL), None,
           prefetches("small", SMALL_REPOS, 2 * SMALL))
bench.finish({"samples": "CPU samples in the prefetch of deps", "all_samples": "all CPU samples"},
             {key: perf.LABELS[key] for key in ("wall_s", "server_cpu_s", "peak_rss_mb")})
