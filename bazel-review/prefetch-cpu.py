#!/usr/bin/env python3
"""Server CPU and wall time of two Bazel binaries when local actions share inputs from a cache.

Every round starts a new server on an empty output base. The inputs come from a remote cache on
this machine, only the consuming actions run. Usage: prefetch-cpu.py BASE FIX CACHE OUT [ROUNDS],
where CACHE is a bazel-remote binary.
"""

import hashlib
import json
import os
import pathlib
import re
import shutil
import statistics
import subprocess
import sys
import time

PORT = 9192
TICKS = os.sysconf("SC_CLK_TCK")
# name: (external inputs, generated inputs, tree children, own generated inputs, actions)
CASES = {
    "shared": (1000, 1000, 500, 0, 2000),
    "shared, without the repo contents cache": (1000, 1000, 500, 0, 2000),
    "own": (0, 0, 0, 20, 1500),
}
# The other cases use --experimental_remote_repo_contents_cache. Without it, the repository rule runs
# again in every round and the external files are local.
WITHOUT_REPO_CACHE = "shared, without the repo contents cache"

EXT_BZL = '''
def _repo_impl(ctx):
    for i in range(ctx.attr.count):
        ctx.file("d%d/f%d" % (i % 50, i), "external %d" % i)
    ctx.file("BUILD", 'filegroup(name = "files", srcs = glob(["d*/*"], allow_empty = True), visibility = ["//visibility:public"])')
    ctx.execute(["sh", "-c", "echo ran >> " + ctx.attr.log])
    return ctx.repo_metadata(reproducible = True)

ext_repo = repository_rule(implementation = _repo_impl, attrs = {"count": attr.int(), "log": attr.string()})
'''

BENCH_BZL = '''
def _impl(ctx):
    shared = list(ctx.files.external)
    for i in range(ctx.attr.generated):
        out = ctx.actions.declare_file("gen/d%d/g%d" % (i % 50, i))
        ctx.actions.run_shell(outputs = [out], command = "echo generated %d > %s" % (i, out.path), mnemonic = "Gen")
        shared.append(out)
    if ctx.attr.tree:
        tree = ctx.actions.declare_directory("tree")
        ctx.actions.run_shell(
            outputs = [tree],
            command = "for i in $(seq %d); do mkdir -p $1/$((i %% 20)); echo tree $i > $1/$((i %% 20))/t$i; done" % ctx.attr.tree,
            arguments = [tree.path],
            mnemonic = "GenTree",
        )
        shared.append(tree)
    shared = depset(shared)
    outs = []
    for i in range(ctx.attr.actions):
        own = []
        if ctx.attr.own:
            own = [ctx.actions.declare_file("own/%d/%d" % (i, j)) for j in range(ctx.attr.own)]
            ctx.actions.run_shell(outputs = own, command = "for f; do echo $f > $f; done", arguments = [f.path for f in own], mnemonic = "GenOwn")
        out = ctx.actions.declare_file("out/%d" % i)
        ctx.actions.run_shell(
            outputs = [out],
            inputs = depset(own + [ctx.file.nonce], transitive = [shared]),
            command = ": > " + out.path,
            mnemonic = "Consume",
        )
        outs.append(out)
    return [DefaultInfo(files = depset(outs))]

bench = rule(
    implementation = _impl,
    attrs = {
        "actions": attr.int(),
        "external": attr.label(),
        "generated": attr.int(),
        "nonce": attr.label(allow_single_file = True),
        "own": attr.int(),
        "tree": attr.int(),
    },
)
'''


def generate(ws, case, log):
    external, generated, tree, own, actions = case
    ws.mkdir(parents=True)
    (ws / "MODULE.bazel").write_text(
        f'ext_repo = use_repo_rule("//:ext.bzl", "ext_repo")\next_repo(name = "ext", count = {external}, log = "{log}")\n')
    (ws / "ext.bzl").write_text(EXT_BZL)
    (ws / "bench.bzl").write_text(BENCH_BZL)
    (ws / "nonce").write_text("")
    (ws / "BUILD").write_text(
        'load(":bench.bzl", "bench")\n'
        f'bench(name = "bench", external = "@ext//:files", generated = {generated}, tree = {tree},'
        f' own = {own}, actions = {actions}, nonce = "nonce")\n')


class Bench:
    def __init__(self, name, out):
        self.case, self.out = CASES[name], out / re.sub(r"\W+", "-", name)
        self.repo_cache = name != WITHOUT_REPO_CACHE
        self.ws, self.log = self.out / "ws", self.out / "repo-runs"
        self.out.mkdir(parents=True)
        self.log.write_text("")
        generate(self.ws, self.case, self.log)

    def command(self, binary, *args):
        return [str(binary), "--ignore_all_rc_files", f"--output_user_root={self.out.parent / 'root'}",
                f"--output_base={self.out / 'ob'}", "--host_jvm_args=-Xmx4g",
                f"--{'' if self.repo_cache else 'no'}experimental_remote_repo_contents_cache", *args]

    def call(self, binary, *args):
        result = subprocess.run(self.command(binary, *args), cwd=self.ws, capture_output=True, text=True,
                                env={**os.environ, "USE_BAZEL_VERSION": ""})
        if result.returncode:
            sys.exit(f"{args}: exit {result.returncode}\n{result.stderr[-4000:]}")
        return result

    def drop(self, binary):
        self.call(binary, "shutdown")
        subprocess.run(["chmod", "-R", "u+w", self.out / "ob"], check=True)
        shutil.rmtree(self.out / "ob")

    def cpu(self, binary):
        pid = self.call(binary, "info", "server_pid").stdout.strip()
        fields = pathlib.Path("/proc", pid, "stat").read_text().rsplit(")", 1)[1].split()
        return (int(fields[11]) + int(fields[12])) / TICKS

    def build(self, binary, upload=False):
        """Builds with a new nonce, so that exactly the consuming actions run."""
        (self.ws / "nonce").write_text(str(time.time_ns()))
        before, start = self.cpu(binary), time.monotonic()
        text = self.call(
            binary, "build", "--color=no", "--curses=no", "--noshow_progress", "--show_result=0",
            f"--remote_cache=grpc://localhost:{PORT}", "--disk_cache=", "--repo_contents_cache=",
            f"--remote_upload_local_results={str(upload).lower()}",
            "--remote_download_minimal", "--spawn_strategy=local",
            "//:bench").stderr
        wall = time.monotonic() - start
        return {"cpu": self.cpu(binary) - before, "wall": wall}, text

    def check(self, text):
        external, generated, tree, own, actions = self.case
        summary = [line for line in text.splitlines() if " process" in line]
        if not summary or f" {actions} local" not in summary[-1]:
            sys.exit(f"{actions} local actions expected: {text[-2000:]}")
        found = {"external": set(), "generated": set(), "tree": set()}
        for path in (self.out / "ob/external").glob("*ext/d*/f*"):
            found["external"].add(path.read_text())
        root = self.out / "ob/execroot/_main/bazel-out"
        for path in root.glob("*/bin/gen/*/*"):
            found["generated"].add(path.read_text())
        for path in root.glob("*/bin/tree/*/*"):
            found["tree"].add(path.read_text())
        wanted = {
            "external": {f"external {i}" for i in range(external)},
            "generated": {f"generated {i}\n" for i in range(generated)},
            "tree": {f"tree {i}\n" for i in range(1, tree + 1)},
        }
        if found != wanted or len(list(root.glob("*/bin/own/*/*"))) != own * actions:
            sys.exit(f"wrong inputs on disk: { {k: len(v) for k, v in found.items()} }")
        return summary[-1]

    def round(self, binary):
        """Returns a build on a new server and the next build on the same server."""
        runs = len(self.log.read_text())
        fresh, text = self.build(binary)
        summary = self.check(text)
        if self.repo_cache and len(self.log.read_text()) != runs:
            sys.exit("the external repository was fetched again, not served from the cache")
        again, text = self.build(binary)
        self.check(text)
        self.drop(binary)
        return {"new server": fresh, "next build": again}, summary


def main():
    base, fix, cache, out = (pathlib.Path(arg).resolve() for arg in sys.argv[1:5])
    rounds = int(sys.argv[5]) if len(sys.argv) > 5 else 10
    out.mkdir(parents=True)
    with open(out / "cache.log", "w") as log:
        server = subprocess.Popen(
            [cache, "--dir", out / "cache", "--max_size", "5", "--grpc_address", f"localhost:{PORT}",
             "--http_address", "localhost:9191", "--access_log_level", "none"], stdout=log, stderr=log)
    try:
        time.sleep(3)
        measure(base, fix, out, rounds)
    finally:
        for pid_file in out.glob("*/ob/server/server.pid.txt"):
            subprocess.run(["kill", pid_file.read_text()], stderr=subprocess.DEVNULL)
        server.terminate()
        server.wait()


def measure(base, fix, out, rounds):
    sides = {"base": base, "fix": fix}
    for name, binary in sides.items():
        print(name, hashlib.sha256(binary.read_bytes()).hexdigest())
    for name in CASES:
        bench = Bench(name, out)
        bench.build(base, upload=True)
        bench.drop(base)
        results = {side: [] for side in sides}
        for number in range(-1, rounds):
            for side in sides if number % 2 == 0 else reversed(sides):
                result, summary = bench.round(sides[side])
                print("RAW", json.dumps({"case": name, "round": number + 1, "side": side, **result,
                                         "load": os.getloadavg()[0]}), summary, flush=True)
                if number >= 0:
                    results[side].append(result)
        for build in ("new server", "next build"):
            for key in ("cpu", "wall"):
                b, f = ([r[build][key] for r in results[side]] for side in ("base", "fix"))
                change = [100 * (y / x - 1) for x, y in zip(b, f)]
                print(f"RESULT {name}, {build}, {key}: base {statistics.median(b):.2f} s ({min(b):.2f} to {max(b):.2f}),"
                      f" fix {statistics.median(f):.2f} s ({min(f):.2f} to {max(f):.2f}),"
                      f" median change {statistics.median(change):+.1f}% ({min(change):+.1f} to {max(change):+.1f}),"
                      f" fix lower in {sum(y < x for x, y in zip(b, f))} of {len(b)} rounds", flush=True)


if __name__ == "__main__":
    main()
