"""usage: bench.py BEFORE AFTER BAZEL_SOURCES WORK_DIR REPOSITORY_CACHE [PAIRS]

Compares bounded deps() queries of two Bazel binaries in alternating pairs."""
import collections
import json
import os
import re
import statistics
import subprocess
import sys
import time

SIDES = ("before", "after")
METRICS = ("wall s", "server CPU s", "peak heap MB", "heap after GC MB")
REAL_TARGET = "//src/main/java/com/google/devtools/build/lib/bazel:BazelServer"

# workspace: "bazel" (the Bazel sources), or the generated "repos", "errors" or "big".
# Only --order_output=full builds a graph. The default "auto" and "no" stream their output from another query environment.
# start: "restart" the server, "expunge" the output base too, or keep it "warm".
Case = collections.namedtuple("Case", "name workspace query start exit_code min_lines repeat expected_errors", defaults=(1, ()))
ERRORS = ("no such package 'missing'", "cycle detected", "no such target '//ok:none'", "boom", "syntax error")
CASES = [
    Case("cold", "bazel", ["deps(%s, 10)" % REAL_TARGET], "restart", 0, 1000),
    Case("cold, unordered", "bazel", ["deps(%s, 10)" % REAL_TARGET, "--order_output=no"], "restart", 0, 1000),
    Case("cold, full order", "bazel", ["deps(%s, 10)" % REAL_TARGET, "--order_output=full"], "restart", 0, 1000),
    Case("warm", "bazel", ["deps(%s, 10)" % REAL_TARGET], "warm", 0, 1000, 50),
    Case("warm, unordered", "bazel", ["deps(%s, 10)" % REAL_TARGET, "--order_output=no"], "warm", 0, 1000, 50),
    Case("warm, full order", "bazel", ["deps(%s, 10)" % REAL_TARGET, "--order_output=full"], "warm", 0, 1000, 50),
    Case("one big package", "big", ["deps(//:one, 1)"], "restart", 0, 2),
    Case("one big package, 1 thread", "big", ["deps(//:one, 1)", "--loading_phase_threads=1"], "restart", 0, 2),
    # These used to load one after the other but ignored the flag. Reported, but not part of the verdict.
    Case("two big packages, 1 thread", "big", ["deps(//:two, 1)", "--loading_phase_threads=1"], "restart", 0, 3),
    Case("shallow", "bazel", ["deps(//src/main/java/com/google/devtools/build/lib/cmdline:cmdline, 1)"], "restart", 0, 10),
    Case("40 repos of 0.3 s", "repos", ["deps(//:wide, 1)"], "expunge", 0, 41),
    Case("fresh output base", "bazel", ["deps(%s, 10)" % REAL_TARGET], "expunge", 0, 1000),
    # Last: a surprise here must not cost the measurements above.
    Case("errors, keep going", "errors", ["deps(//:top, 2)", "--keep_going"], "restart", 3, 1, 1, ERRORS),
]
# Only the results are compared. Without --keep_going, which error comes first may vary.
COMPARED = [
    Case("errors, keep going, unordered", "errors", ["deps(//:top, 2)", "--keep_going", "--order_output=no"], "restart", 3, 1, 1, ERRORS),
    Case("errors, keep going, full order", "errors", ["deps(//:top, 2)", "--keep_going", "--order_output=full"], "restart", 3, 1, 1, ERRORS),
    Case("errors, full order", "errors", ["deps(//:top, 2)", "--nokeep_going", "--order_output=full"], "restart", 7, 0),
    Case("errors", "errors", ["deps(//:top, 2)", "--nokeep_going"], "restart", 7, 0),
    Case("errors, unordered", "errors", ["deps(//:top, 2)", "--nokeep_going", "--order_output=no"], "restart", 7, 0),
]

# Decided before the first run. A change needs the median and nine of ten pairs.
GAIN_CASES = ("cold", "fresh output base")
GAIN = {"wall s": -10, "server CPU s": -10, "peak heap MB": -10}
LOSS_CASES = ("cold", "cold, unordered", "cold, full order", "warm", "warm, unordered", "warm, full order",
              "one big package", "one big package, 1 thread", "shallow", "errors, keep going", "fresh output base")
LOSS = {"wall s": 5, "server CPU s": 5, "peak heap MB": 10}


def fail(message):
    raise SystemExit("BENCHMARK FAILED: " + message)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def make_repos(ws, count=40):
    names = ["r%d" % i for i in range(count)]
    write(ws + "/MODULE.bazel", 'slow = use_extension("//:slow.bzl", "slow")\nuse_repo(slow, %s)\n' % json.dumps(names)[1:-1])
    write(ws + "/slow.bzl", """def _repo(rctx):
    rctx.execute(["sleep", "0.3"])
    rctx.file("BUILD.bazel", 'filegroup(name = "t", visibility = ["//visibility:public"])')

_slow_repo = repository_rule(implementation = _repo)

def _slow(_mctx):
    for i in range(%d):
        _slow_repo(name = "r%%d" %% i)

slow = module_extension(implementation = _slow)
""" % count)
    write(ws + "/BUILD.bazel", 'filegroup(name = "wide", srcs = ["@r%%d//:t" %% i for i in range(%d)])\n' % count)


def make_errors(ws):
    write(ws + "/MODULE.bazel", "")
    write(ws + "/BUILD", 'filegroup(name = "top", srcs = ["//missing", "//cycle", "//ok:none", "//evaluation", "//syntax", "//ok"])\n')
    write(ws + "/ok/BUILD", 'filegroup(name = "ok", srcs = ["//missing2"])\n')
    write(ws + "/evaluation/BUILD", 'filegroup(name = "evaluation")\nfail("boom")\n')
    write(ws + "/syntax/BUILD", 'filegroup(name = "syntax"\n')
    write(ws + "/cycle/BUILD", 'load("//cycle:a.bzl", "a")\nfilegroup(name = "cycle")\n')
    write(ws + "/cycle/a.bzl", 'load("//cycle:b.bzl", "b")\na = b\n')
    write(ws + "/cycle/b.bzl", 'load("//cycle:a.bzl", "a")\nb = a\n')


def make_big(ws, files=300, globs=200):
    write(ws + "/MODULE.bazel", "")
    write(ws + "/BUILD", 'filegroup(name = "one", srcs = ["//big1"])\nfilegroup(name = "two", srcs = ["//big1", "//big2"])\n')
    body = "".join("def f%d(x):\n    return [x + i for i in range(10)]\n\n" % i for i in range(200))
    for package in ("big1", "big2"):
        d = "%s/%s" % (ws, package)
        for i in range(files):
            write("%s/l%d.bzl" % (d, i), body + "V = %d\n" % i)
        for i in range(globs):
            for j in range(20):
                write("%s/d%d/s%d/f.txt" % (d, i, j), "")
        loads = "".join('load(":l%d.bzl", v%d = "V")\n' % (i, i) for i in range(files))
        rules = "".join('filegroup(name = "g%d", srcs = glob(["d%d/**/*.txt"]))\n' % (i, i) for i in range(globs))
        write(d + "/BUILD", loads + 'filegroup(name = "%s")\n' % package + rules)


UNITS = {"B": 1e-6, "K": 2**10 / 1e6, "M": 2**20 / 1e6, "G": 2**30 / 1e6, "KB": 1e-3, "MB": 1, "GB": 1e3}


def parse_size(text):
    m = re.fullmatch(r"(\d+)([A-Z]+)", text.strip())
    if not m or m[2] not in UNITS:
        fail("not a size: %r" % text)
    return int(m[1]) * UNITS[m[2]]


def heap_before_collections(gc_log):
    """The heap size in MB at the start of each collection."""
    return [parse_size(m) for m in re.findall(r"\b(\d+[KMG])->\d+[KMG]\(\d+[KMG]\)", gc_log)]


def normal_errors(stderr, output_base):
    noise = re.compile(r"^(\s*|Loading:.*|Computing main repo mapping:.*|INFO: Invocation ID:.*|Starting local Bazel server.*"
                       r"|\$TEST_TMPDIR defined:.*|Extracting Bazel installation.*)$")
    lines = stderr.replace(output_base, "OUTPUT_BASE").splitlines()
    return tuple(sorted(line for line in lines if not noise.match(line)))


def cpu_seconds(stat):
    fields = stat.rsplit(")", 1)[1].split()
    return (int(fields[11]) + int(fields[12])) / os.sysconf("SC_CLK_TCK")


class Bench:
    def __init__(self, binaries, sources, work, repository_cache):
        self.binaries, self.work = binaries, work
        self.workspaces = {"bazel": sources, "repos": work + "/repos", "errors": work + "/errors", "big": work + "/big"}
        make_repos(self.workspaces["repos"])
        make_errors(self.workspaces["errors"])
        make_big(self.workspaces["big"])
        write(work + "/bazelrc", "common --repository_cache=%s\ncommon --repo_contents_cache=\n"
              "common --noshow_progress --color=no --curses=no --noannounce_rc\n" % repository_cache)

    def base(self, side, workspace):
        return "%s/%s-%s" % (self.work, side, workspace)

    def run(self, side, workspace, *args, codes=(0,)):
        base = self.base(side, workspace)
        r = subprocess.run(
            [self.binaries[side], "--nohome_rc", "--nosystem_rc", "--bazelrc=%s/bazelrc" % self.work,
             "--output_user_root=%s/root" % self.work, "--output_base=" + base,
             "--host_jvm_args=-Xlog:gc:file=%s.gc.log::filecount=0" % base, *args],
            cwd=self.workspaces[workspace], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        if r.returncode not in codes:
            fail("%s %s: exit %d instead of %s\n%s" % (side, args, r.returncode, codes, r.stderr[-5000:]))
        return r

    def query(self, side, case):
        r = self.run(side, case.workspace, "query", *case.query, codes=(case.exit_code,))
        lines = r.stdout.splitlines()
        if len(lines) < case.min_lines:
            fail("%s, %s: %d lines instead of at least %d" % (case.name, side, len(lines), case.min_lines))
        for error in case.expected_errors:
            if error not in r.stderr:
                fail("%s, %s: no error with %r in\n%s" % (case.name, side, error, r.stderr[-5000:]))
        if "--order_output=no" in case.query:
            lines.sort()
        return r.returncode, tuple(lines), normal_errors(r.stderr, self.base(side, case.workspace))

    def prepare(self, side, case):
        if case.start == "restart":
            self.run(side, case.workspace, "shutdown")
        elif case.start == "expunge":
            self.run(side, case.workspace, "clean", "--expunge")

    def sample(self, side, case):
        self.prepare(side, case)
        pid = self.run(side, case.workspace, "info", "server_pid").stdout.strip()
        gc_log = self.base(side, case.workspace) + ".gc.log"
        with open(gc_log) as log:
            log.seek(0, os.SEEK_END)
            with open("/proc/%s/stat" % pid) as f:
                cpu = cpu_seconds(f.read())
            start = time.monotonic()
            results = {self.query(side, case) for _ in range(case.repeat)}
            wall = time.monotonic() - start
            with open("/proc/%s/stat" % pid) as f:
                cpu = cpu_seconds(f.read()) - cpu
            used = parse_size(self.run(side, case.workspace, "info", "used-heap-size").stdout)
            peak = max([used] + heap_before_collections(log.read()))
        after_gc = parse_size(self.run(side, case.workspace, "info", "used-heap-size-after-gc").stdout)
        return dict(zip(METRICS, (wall / case.repeat, cpu / case.repeat, peak, after_gc))), results

    def shutdown(self, case):
        for side in SIDES:
            self.run(side, case.workspace, "shutdown")


def order(pair):
    return SIDES if pair % 2 == 0 else SIDES[::-1]


def same_results(before, after):
    """Whether every result of the new binary is one that the old binary also gives."""
    return bool(after) and after <= before


def compare(samples, metric):
    a, b = ([s[metric] for s in samples[side]] for side in SIDES)
    ma, mb = statistics.median(a), statistics.median(b)
    return {"before": (ma, min(a), max(a)), "after": (mb, min(b), max(b)),
            "change": (mb / ma - 1) * 100 if ma else 0.0,
            "won": sum(y < x for x, y in zip(a, b)), "lost": sum(y > x for x, y in zip(a, b)), "pairs": len(a)}


def table(name, samples):
    rows = []
    for metric in METRICS:
        c = compare(samples, metric)
        cells = ["%.3f (%.3f to %.3f)" % c[side] for side in SIDES]
        rows.append("| %s | %s | %s | %s | %+.1f%% | %d of %d |" % (name, metric, *cells, c["change"], c["won"], c["pairs"]))
    return "\n".join(rows)


def verdict(samples, different, finished, wanted=tuple(c.name for c in CASES)):
    if different:
        return "NO PR: different results in " + ", ".join(different)
    if not finished or any(name not in samples for name in wanted):
        return "INCOMPLETE: a case failed or did not run"
    enough = lambda count, pairs: pairs >= 10 and count >= 0.9 * pairs
    gains, losses = [], []
    for name in wanted:
        for metric in METRICS:
            c = compare(samples[name], metric)
            text = "%s %s %+.1f%%" % (name, metric, c["change"])
            if name in GAIN_CASES and metric in GAIN and c["change"] <= GAIN[metric] and enough(c["won"], c["pairs"]):
                gains.append(text)
            if name in LOSS_CASES and metric in LOSS and c["change"] >= LOSS[metric] and enough(c["lost"], c["pairs"]):
                losses.append(text)
    if losses:
        return "NO PR as it is: slower or larger: %s. Gains: %s" % ("; ".join(losses), "; ".join(gains) or "none")
    return "GAIN: " + "; ".join(gains) if gains else "NO PR: no clear gain"


def main(argv):
    before, after, sources, work, cache = map(os.path.abspath, argv[1:6])
    pairs = int(argv[6]) if len(argv) > 6 else 10
    bench = Bench({"before": before, "after": after}, sources, work, cache)
    samples, different, finished = {}, [], False
    say = lambda text: print(text, flush=True)

    def check(case, results):
        if len(results["before"]) > 1:
            say("%s: the old binary gave %d different results itself" % (case.name, len(results["before"])))
        if same_results(results["before"], results["after"]):
            say("RESULTS %s: the same" % case.name)
            return
        different.append(case.name)
        say("RESULTS %s: DIFFERENT" % case.name)
        for side in SIDES:
            code, lines, errors = min(results[side])
            say("%s: %d variants, exit %d, %d lines\n%s" % (side, len(results[side]), code, len(lines), "\n".join(errors)[:8000]))
        for old, new in zip(min(results["before"])[1:], min(results["after"])[1:]):
            say("only before: %s\nonly after: %s" % (sorted(set(old) - set(new))[:20], sorted(set(new) - set(old))[:20]))

    say("%d CPUs, %d pairs" % (os.cpu_count(), pairs))
    try:
        for case in CASES:
            started = time.monotonic()
            for side in SIDES:
                # Fetches the repos and fills the file cache. A warm server also gets its JIT compilation.
                for _ in range(2 * case.repeat if case.start == "warm" else 1):
                    _, lines, _ = bench.query(side, case)
            one = {side: [] for side in SIDES}
            results = {side: set() for side in SIDES}
            for pair in range(pairs):
                for side in order(pair):
                    sample, seen = bench.sample(side, case)
                    one[side].append(sample)
                    results[side] |= seen
                    if case.start != "warm":
                        bench.run(side, case.workspace, "shutdown")
            bench.shutdown(case)
            samples[case.name] = one
            say("\n| case | | before, median (range) | after, median (range) | change | pairs won |\n|---|---|---|---|---|---|")
            say(table(case.name, one))
            say("%d lines of output, %.0f s for the case, load %.1f" % (len(lines), time.monotonic() - started, os.getloadavg()[0]))
            check(case, results)
            say("RAW " + json.dumps({case.name: one}))
        for case in COMPARED:
            results = {side: set() for side in SIDES}
            for pair in range(pairs):
                for side in order(pair):
                    bench.prepare(side, case)
                    results[side].add(bench.query(side, case))
            check(case, results)
        bench.shutdown(COMPARED[0])
        finished = True
    finally:
        text = "VERDICT " + verdict(samples, different, finished)
        say(text)
        if os.environ.get("GITHUB_STEP_SUMMARY"):
            head = "| case | | before | after | change | pairs won |\n|---|---|---|---|---|---|\n"
            with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
                f.write(head + "\n".join(table(n, s) for n, s in samples.items()) + "\n\n" + text + "\n")
    return 1 if different else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
