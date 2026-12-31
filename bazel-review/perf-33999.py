"""Shuts the server down after builds that keep a few or very many files in their sandboxes."""

import pathlib
import shutil
import subprocess
import time

import pairs
import perf

bench = perf.Benchmark(__doc__)
LEFT_LIMIT = 1000
GONE_LIMIT_S = 180
# mnemonics, actions that run at once for each, inputs of each action
CASES = [
    (0, 0, 0),
    (1, 4, 10),
    (1, 4, bench.size(5000, 50)),
    (4, 4, bench.size(6250, 60)),
    (4, 4, bench.size(25000, 70)),
]

bench.write("MODULE.bazel", 'module(name = "shutdown")\n')
bench.write("BUILD.bazel", "")
bench.write("work.bzl", '''
def _impl(ctx):
    outs = []
    for m in range(ctx.attr.mnemonics):
        for a in range(ctx.attr.actions):
            out = ctx.actions.declare_file("out/%d-%d" % (m, a))
            ctx.actions.run_shell(
                outputs = [out],
                inputs = ctx.files.srcs,
                command = "sleep 1; echo > $1",
                arguments = [out.path],
                mnemonic = "Work%d" % m,
            )
            outs.append(out)
    return [DefaultInfo(files = depset(outs))]

work = rule(
    implementation = _impl,
    attrs = {"srcs": attr.label_list(allow_files = True), "mnemonics": attr.int(), "actions": attr.int()},
)
''')
for number, (mnemonics, actions, inputs) in enumerate(CASES):
    for i in range(inputs):
        bench.write(f"case{number}/tree/d{i // 20}/f{i}", "")
    bench.write(f"case{number}/nonce", "")
    bench.write(f"case{number}/BUILD.bazel", f'''load("//:work.bzl", "work")

work(
    name = "work",
    srcs = ["nonce"] + glob(["tree/**"], allow_empty = True),
    actions = {actions},
    mnemonics = {mnemonics},
)
''')


def count_files(sandbox, limit):
    count = 0
    for name in ("sandbox_stash", "_moved_trash_dir"):
        for _, _, files in (sandbox / name).walk():
            count += len(files)
            if count >= limit:
                return limit
    return count


def server_cpu(pid):
    fields = pathlib.Path("/proc", pid, "stat").read_text().rsplit(")", 1)[1].split()
    return (int(fields[11]) + int(fields[12])) / pairs.TICKS


def measure(number):
    mnemonics, actions, _ = CASES[number]

    def run(bazel):
        bench.write(f"case{number}/nonce", str(time.time_ns()))
        bazel.build(f"//case{number}:work", "--spawn_strategy=sandboxed", "--jobs=16",
                    "--local_resources=cpu=16")
        sandbox = bazel.output_base / "sandbox"
        kept = len(list(sandbox.glob("sandbox_stash/Work*/*")))
        if kept != mnemonics * actions:
            raise SystemExit(f"{kept} sandboxes were kept instead of {mnemonics * actions}")
        pid = bazel("info", "server_pid").stdout.strip()
        before = cpu = server_cpu(pid)
        start = time.monotonic()
        client = subprocess.Popen(bazel.command + ["shutdown"], cwd=bazel.workspace,
                                  stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        while client.poll() is None:
            try:
                cpu = server_cpu(pid)
            except (FileNotFoundError, ProcessLookupError):
                pass
            time.sleep(0.005)
        wall = time.monotonic() - start
        if client.returncode:
            raise SystemExit(f"shutdown: exit {client.returncode}")
        left = count_files(sandbox, LEFT_LIMIT)
        while count_files(sandbox, 1) and time.monotonic() - start < GONE_LIMIT_S:
            time.sleep(0.05)
        gone = time.monotonic() - start
        if count_files(sandbox, 1):
            shutil.rmtree(sandbox)
        return {"wall_s": round(wall, 3), "server_cpu_s": round(cpu - before, 2),
                "gone_s": round(gone, 3), "left": left}
    return run


for number, (mnemonics, actions, inputs) in enumerate(CASES):
    files = mnemonics * actions * inputs
    bench.case(f"{files:,} files in {mnemonics * actions} sandboxes" if files else "no sandboxes",
               measure(number), "left" if files >= 100_000 else None)
bench.finish({"left": f"files left when bazel shutdown returns, counted up to {LEFT_LIMIT:,}"}, {
    "wall_s": "bazel shutdown, wall time, s",
    "server_cpu_s": "server CPU during the shutdown, s",
    "gone_s": "time until all files are gone, s",
})
