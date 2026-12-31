"""Compares live heap and wall time of two Bazel binaries on a build with a genquery.

Usage: genquery-scope.py synthetic|real <work folder with bins/before and bins/after> <stop time in epoch seconds>
"""
import collections
import glob
import hashlib
import math
import os
import pathlib
import statistics
import subprocess
import sys
import time

HEAP_LIMIT = -8.0
TIME_LIMIT = 2.0
PRECISION = 0.75
FLAG = "--heuristically_drop_nodes"
VARIANTS = {
    "before": ("before", []),
    "after": ("after", []),
    "before+flag": ("before", [FLAG]),
    "after+flag": ("after", [FLAG]),
}
GUARD = "//build/dist-tool-guards:distribution_build_scripts_paths"
SCOPE_CLASS = "com.google.devtools.build.lib.rules.genquery.GenQueryPackageProvider"
PACKAGE_CLASS = "com.google.devtools.build.lib.skyframe.PackageValue"

Case = collections.namedtuple("Case", "xmx heap_rounds flag_rounds min_rounds max_rounds")
CASES = {
    "synthetic": Case("2g", 3, 20, 20, 80),
    "real": Case("8g", 3, 3, 10, 60),
}
PACKAGES = 1500
TARGETS = 15


class Failed(Exception):
    pass


def say(text):
    print(text, flush=True)


def parse_histogram(text):
    counts, total = {}, None
    for line in text.splitlines():
        fields = line.split()
        if len(fields) >= 4 and fields[0].endswith(":") and fields[0][:-1].isdigit():
            counts[fields[3]] = int(fields[1])
        elif len(fields) == 3 and fields[0] == "Total":
            total = int(fields[2])
    if total is None or not counts:
        raise Failed("the class histogram can't be read")
    return total, counts.get(SCOPE_CLASS, 0), counts.get(PACKAGE_CLASS, 0)


def median_interval(values):
    """The 95% interval of the median, without assumptions about the distribution. None below 6 values."""
    values, n, tail, k = sorted(values), len(values), 0.0, 0
    while k < n:
        tail += math.comb(n, k) / 2**n
        if tail > 0.025:
            break
        k += 1
    return (values[k - 1], values[n - k]) if k else None


def changes(rounds):
    """The change in percent for each round of (before runs, after runs)."""
    return [100 * (sum(after) / sum(before) - 1) for before, after in rounds]


def precise(rounds):
    interval = median_interval(changes(rounds))
    return interval is not None and (interval[1] - interval[0]) / 2 <= PRECISION


def heap_change(heap, before="before", after="after"):
    return 100 * (statistics.median(heap[after]) / statistics.median(heap[before]) - 1)


def time_result(rounds):
    interval = median_interval(changes(rounds))
    if interval is None or interval[0] <= TIME_LIMIT < interval[1]:
        return "UNCLEAR", interval
    return ("OK" if interval[1] <= TIME_LIMIT else "TOO SLOW"), interval


def verdict(heap, rounds, same_output):
    heap_ok = heap_change(heap) <= HEAP_LIMIT
    result, _ = time_result(rounds)
    if not same_output:
        return "FAIL: the genquery output differs"
    if not heap_ok or result == "TOO SLOW":
        return "NO GAIN: don't send the change"
    if result == "UNCLEAR":
        return f"UNCLEAR: this run can't tell a {TIME_LIMIT:g}% time difference from noise, so it is not a pass"
    return "PASS"


def generate(ws, run):
    def write(name, text):
        path = ws / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    write("MODULE.bazel", "")
    write("defs/BUILD", "")
    write("defs/lib.bzl", '''
def _impl(ctx):
    for i in range(2):
        out = ctx.actions.declare_file("%s.%d" % (ctx.label.name, i))
        ctx.actions.write(out, ctx.label.name)
    return [DefaultInfo(files = depset())]

lib = rule(
    implementation = _impl,
    attrs = {
        "deps": attr.label_list(),
        "srcs": attr.label_list(allow_files = True),
        "values": attr.string_list(),
    },
)
''')
    for p in range(PACKAGES):
        lines = ['load("//defs:lib.bzl", "lib")']
        for t in range(TARGETS):
            deps = [f":t{t - 1}"] if t else [f"//p{p // 2}:t{TARGETS - 1}"] if p else []
            values = [f"value_{p}_{t}_{i}" for i in range(6)]
            lines.append(
                f'lib(name = "t{t}", srcs = ["s{t}.txt"], deps = {deps!r}, values = {values!r},'
                ' visibility = ["//visibility:public"])'
            )
            write(f"p{p}/s{t}.txt", "")
        write(f"p{p}/BUILD", "\n".join(lines) + "\n")
    write("all/BUILD", f'''
load("//defs:lib.bzl", "lib")
lib(
    name = "all",
    deps = ["//p%d:t{TARGETS - 1}" % i for i in range({PACKAGES})],
    visibility = ["//visibility:public"],
)
''')
    write("top/BUILD", f'''
genquery(
    name = "q",
    expression = "deps(//all:all)",
    scope = ["//all:all"],
)
genrule(
    name = "top",
    srcs = [":q", "//all:all"],
    outs = ["top.txt"],
    cmd = "touch {run}/mark; for i in $$(seq 3000); do [ -e {run}/go ] && break; sleep 0.1; done;" +
          " cat $(location :q) > $@",
)
''')


def find_jcmd(pid):
    java = pathlib.Path(os.readlink(f"/proc/{pid}/exe")).parent
    homes = sorted((os.environ[k] for k in os.environ if k.startswith("JAVA_HOME")), reverse=True)
    for path in [java / "jcmd"] + [pathlib.Path(home) / "bin/jcmd" for home in homes]:
        if path.exists() and subprocess.run([path, str(pid), "VM.version"], capture_output=True).returncode == 0:
            return str(path)
    raise Failed("no jcmd that can read the server")


class Bench:
    def __init__(self, name, work, stop):
        self.name, self.case, self.work, self.stop = name, CASES[name], work, stop
        self.ws, self.run, self.logs = work / "ws", work / "run", work / "logs"
        self.base = work / "root/ob"
        self.heap = collections.defaultdict(list)
        self.rounds, self.flag_rounds = [], []
        self.outputs = {}
        self.count = 0

    def command(self, variant, command, args):
        binary, extra = VARIANTS[variant]
        line = [str(self.work / "bins" / binary), "--nohome_rc", "--nosystem_rc"]
        if self.name == "synthetic":
            line.append("--noworkspace_rc")
        line += [f"--output_user_root={self.work / 'root'}", f"--output_base={self.base}",
                 f"--host_jvm_args=-Xmx{self.case.xmx}", command]
        if command != "build":
            return line
        self.count += 1
        line += ["--noannounce_rc", "--notrack_incremental_state", "--lockfile_mode=update", "--color=no",
                 "--curses=no", "--show_progress_rate_limit=60"]
        if self.name == "synthetic":
            line += ["--spawn_strategy=local", f"--action_env=RUN_ID={self.count}", "--symlink_prefix=out-"]
        else:
            line += ["--discard_analysis_cache", "--disk_cache=", "--remote_cache=",
                     "--local_resources=memory=4000", "--symlink_prefix=/"]
        return line + extra + args

    def targets(self):
        if self.name == "synthetic":
            return ["//top"]
        return ["--output_groups=none", "--norun_validations", GUARD, "//build:idea_community"]

    def start(self, variant, label, args):
        with open(self.logs / f"{label}.log", "w") as log:
            return subprocess.Popen(self.command(variant, "build", args), cwd=self.ws, stdout=log, stderr=log)

    def finish(self, process, label):
        try:
            code = process.wait(timeout=5400)
        except subprocess.TimeoutExpired:
            process.kill()
            code = "timeout"
        if code != 0:
            say("".join((self.logs / f"{label}.log").read_text(errors="replace").splitlines(True)[-60:]))
            raise Failed(f"{label}: exit {code}")

    def shutdown(self, variant):
        subprocess.run(self.command(variant, "shutdown", []), cwd=self.ws, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def histogram(self):
        pid = (self.base / "server/server.pid.txt").read_text().strip()
        jcmd = find_jcmd(pid)
        for _ in range(2):
            text = subprocess.run([jcmd, pid, "GC.class_histogram"], check=True, capture_output=True, text=True).stdout
        return parse_histogram(text)

    def record_heap(self, variant, label, sample, keep):
        total, scopes, packages = sample
        say(f"RAW heap {self.name} {label} {variant} bytes={total} scopes={scopes} packages={packages}")
        if packages >= 100:
            raise Failed(f"{label}: the discard didn't run")
        if variant in ("before", "after") and (scopes > 0) != (variant == "before"):
            raise Failed(f"{label}: {scopes} scopes in memory")
        if keep:
            self.heap[variant].append(total)

    def heap_during_action(self, variant, label, keep):
        mark, go = self.run / "mark", self.run / "go"
        mark.unlink(missing_ok=True)
        go.unlink(missing_ok=True)
        process = self.start(variant, label, self.targets())
        try:
            for _ in range(6000):
                if mark.exists() or process.poll() is not None:
                    break
                time.sleep(0.1)
            if not mark.exists():
                self.finish(process, label)
                raise Failed(f"{label}: the action didn't start")
            for _ in range(10):
                sample = self.histogram()
                if sample[2] < 100:
                    break
                time.sleep(1)
        finally:
            go.touch()
        self.finish(process, label)
        self.record_heap(variant, label, sample, keep)
        self.outputs[variant] = hashlib.sha256((self.ws / "out-bin/top/top.txt").read_bytes()).hexdigest()
        self.shutdown(variant)

    def timed(self, variant, label, heap=False, keep=True):
        begin = time.monotonic()
        self.finish(self.start(variant, label, self.targets()), label)
        seconds = time.monotonic() - begin
        say(f"RAW time {self.name} {label} {variant} seconds={seconds:.3f}")
        if heap:
            self.record_heap(variant, label, self.histogram(), keep)
        self.shutdown(variant)
        return seconds

    def real_output(self, variant):
        pattern = str(self.base / "execroot/_main/bazel-out/*/bin" / GUARD[2:].replace(":", "/"))
        for path in glob.glob(pattern):
            os.remove(path)
        label = f"output-{variant}"
        self.finish(self.start(variant, label, [GUARD]), label)
        self.shutdown(variant)
        files = glob.glob(pattern)
        if len(files) != 1:
            raise Failed(f"{label}: {len(files)} output files")
        self.outputs[variant] = hashlib.sha256(pathlib.Path(files[0]).read_bytes()).hexdigest()

    def prepare(self):
        self.run.mkdir()
        self.logs.mkdir()
        if self.name == "synthetic":
            generate(self.ws, self.run)
            for r in range(self.case.heap_rounds + 1):
                for variant in VARIANTS:
                    self.heap_during_action(variant, f"heap-{r}-{variant}", keep=r > 0)
            for variant in VARIANTS:
                self.timed(variant, f"warmup-{variant}")
        else:
            for variant in VARIANTS:
                self.timed(variant, f"warmup-{variant}", heap=True, keep=False)
            for variant in ("before", "after"):
                self.real_output(variant)
        for variant, digest in self.outputs.items():
            say(f"RAW output {self.name} {variant} sha256={digest}")

    def round(self, number):
        first = list(VARIANTS) if number <= self.case.flag_rounds else ["before", "after"]
        if number % 2 == 0:
            first = [v for pair in zip(first[1::2], first[::2]) for v in pair]
        times = collections.defaultdict(list)
        for part, order in enumerate((first, first[::-1])):
            for variant in order:
                heap = self.name == "real" and part == 0 and number <= self.case.heap_rounds
                times[variant].append(self.timed(variant, f"round-{number}-{part}-{variant}", heap))
        self.rounds.append((times["before"], times["after"]))
        if "before+flag" in times:
            self.flag_rounds.append((times["before+flag"], times["after+flag"]))

    def measure(self):
        longest = 0
        for number in range(1, self.case.max_rounds + 1):
            begin = time.time()
            if begin + 1.2 * longest > self.stop:
                say(f"Out of time after {number - 1} rounds")
                break
            self.round(number)
            longest = max(longest, time.time() - begin)
            # The number of rounds depends on the noise only, never on the result.
            if number >= self.case.min_rounds and precise(self.rounds):
                break

    def report(self):
        for variant in VARIANTS:
            data = [value / 2**20 for value in self.heap[variant]]
            if data:
                say(f"{self.name} heap {variant}: median {statistics.median(data):.1f} MB,"
                    f" {min(data):.1f} to {max(data):.1f}, {len(data)} runs")
        if not self.heap["before"] or not self.heap["after"] or not self.rounds:
            raise Failed("not enough runs for a verdict")
        for label, rounds in (("", self.rounds), ("+flag", self.flag_rounds)):
            for side, name in enumerate(("before", "after")):
                data = [value for pair in rounds for value in pair[side]]
                if data:
                    say(f"{self.name} time {name}{label}: median {statistics.median(data):.2f} s,"
                        f" {min(data):.2f} to {max(data):.2f}, {len(data)} runs")
            say(f"{self.name} time change per round{label}: " + " ".join(f"{c:+.2f}%" for c in changes(rounds)))
        self.summary("", self.rounds, "before", "after")
        if self.flag_rounds and self.heap["before+flag"] and self.heap["after+flag"]:
            self.summary(f" with {FLAG} (no limit)", self.flag_rounds, "before+flag", "after+flag")
        same = len(self.outputs) >= 2 and len(set(self.outputs.values())) == 1
        say(f"{self.name} genquery output: {'same' if same else 'DIFFERS'}")
        result = verdict(self.heap, self.rounds, same)
        say(f"VERDICT {self.name}: {result}")
        say("The change needs a PASS in both the synthetic and the real case.")
        return result == "PASS"

    def summary(self, label, rounds, before, after):
        result, interval = time_result(rounds)
        text = f"{interval[0]:+.2f}% to {interval[1]:+.2f}%" if interval else "too few rounds"
        say(f"{self.name} heap change{label}: {heap_change(self.heap, before, after):+.1f}%"
            + ("" if label else f" (limit {HEAP_LIMIT:+g}%)"))
        say(f"{self.name} time change{label}: median {statistics.median(changes(rounds)):+.2f}%,"
            f" 95% interval {text}, {len(rounds)} rounds" + ("" if label else f" (limit {TIME_LIMIT:+g}%): {result}"))


def main(name, work, stop):
    bench = Bench(name, pathlib.Path(work), float(stop))
    try:
        bench.prepare()
        bench.measure()
        return 0 if bench.report() else 1
    except Failed as error:
        say(f"VERDICT {name}: FAILED, no result: {error}")
        return 1


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
