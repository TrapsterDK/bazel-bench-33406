"""Times the same steps with two Bazel binaries, one at a time in the order A B B A.

usage: fork-windows-speed.py DIR WORKER ROUNDS, with DIR/fork.exe and DIR/rc5.exe
"""

import collections
import os
import pathlib
import shutil
import socket
import stat
import statistics
import subprocess
import sys
import time

OUT = pathlib.Path(sys.argv[1])
WORKER = sys.argv[2]
ROUNDS = int(sys.argv[3])
VARIANTS = ("fork", "rc5")

MODULE = """\
module(name = "speed")
files = use_repo_rule("//:files.bzl", "files")
""" + "".join(f'files(name = "files{i}", salt = "SALT")\n' for i in range(5))
FILES_BZL = """\
def _files_impl(rctx):
    for i in range(200):
        rctx.file("dir%d/file%d.txt" % (i % 10, i), "%s %s %d" % (rctx.name, rctx.attr.salt, i))
    rctx.file("BUILD.bazel", 'filegroup(name = "all", srcs = glob(["**/*.txt"]), visibility = ["//visibility:public"])')
    print("FETCHED " + rctx.name)
    return rctx.repo_metadata(reproducible = True)

files = repository_rule(_files_impl, attrs = {"salt": attr.string()})
"""
BUILD = """\
[genrule(
    name = "gen%d" % i,
    srcs = ["@files%d//:all"],
    outs = ["gen%d.txt"],
    cmd = "cat $(SRCS) > $@",
) for i in range(5)]
""".replace('"@files%d//:all"', '"@files%d//:all" % i').replace('"gen%d.txt"', '"gen%d.txt" % i')

times = {v: collections.defaultdict(list) for v in VARIANTS}
expunges = {v: collections.Counter() for v in VARIANTS}


class Bazel:
    def __init__(self, variant, port):
        self.variant = variant
        self.port = port
        self.exe = str(OUT / f"{variant}.exe")
        self.root = OUT / f"root-{variant}"
        self.project = OUT / f"project-{variant}"
        self.contents = OUT / f"contents-{variant}"
        self.downloads = OUT / f"downloads-{variant}"
        self.remote = False

    def write_project(self, salt):
        self.project.mkdir(exist_ok=True)
        (self.project / "MODULE.bazel").write_text(MODULE.replace("SALT", salt))
        (self.project / "files.bzl").write_text(FILES_BZL)
        (self.project / "BUILD.bazel").write_text(BUILD)

    def run(self, step, command, *args, root=None, check=True):
        """Runs a command, and records its time unless step is None."""
        line = [self.exe, "--ignore_all_rc_files", f"--output_user_root={root or self.root}"]
        if self.remote:
            line.append("--experimental_remote_repo_contents_cache")
        line.append(command)
        if command == "build":
            line += [f"--repository_cache={self.downloads}", "--color=no", "--curses=no"]
            line.append(f"--profile={OUT / f'{self.variant}-{step}.profile.gz'}")
            if self.remote:
                line += ["--repo_contents_cache=", f"--remote_cache=grpc://localhost:{self.port}"]
            else:
                line.append(f"--repo_contents_cache={self.contents}")
        line += args
        start = time.perf_counter()
        # A server that is started keeps inherited pipes open, so the output goes to a file.
        with open(OUT / "output.txt", "w+b") as output:
            code = subprocess.run(line, cwd=self.project, stdout=output, stderr=output, timeout=900).returncode
            seconds = time.perf_counter() - start
            output.seek(0)
            text = output.read().decode(errors="replace")
        if check and code:
            sys.exit(f"{self.variant} {step} {command} exited with {code}:\n{text}")
        if step:
            times[self.variant][step].append(seconds)
        return code, text

    def expunge(self, step=None):
        code, text = self.run(step, "clean", "--expunge", check=False)
        expunges[self.variant][code] += 1
        if code:
            if step:
                times[self.variant][step][-1] = None
            print(f"EXPUNGE {self.variant} exit={code}\n{text}", flush=True)
            self.run(None, "shutdown", check=False)
            self.run(None, "clean", "--expunge")


def make_writable_and_retry(function, path, _):
    try:
        os.chmod(path, stat.S_IRWXU)
        function(path)
    except OSError:
        pass


def remove(path):
    # The server that had files in it open may need a moment to exit.
    for _ in range(20):
        shutil.rmtree(path, onerror=make_writable_and_retry)
        if not path.exists():
            return
        time.sleep(0.5)
    sys.exit(f"could not delete {path}")


def expect_fetches(bazel, text, count):
    if text.count("FETCHED") != count:
        sys.exit(f"{bazel.variant}: expected {count} fetches:\n{text}")


def session(bazel, number):
    bazel.write_project(f"{number}")

    first = OUT / f"first-{bazel.variant}"
    bazel.run("first_run_with_extraction", "info", "server_pid", root=first)
    bazel.run(None, "shutdown", root=first)
    remove(first)

    bazel.run("cold_start", "info", "server_pid")
    bazel.run("info_on_warm_server", "info", "server_pid")
    bazel.run("shutdown", "shutdown")
    bazel.run("start_right_after_shutdown", "info", "server_pid")
    bazel.expunge()

    remove(bazel.contents)
    bazel.run("start_with_new_output_base", "info", "server_pid")
    _, text = bazel.run("fetch_into_contents_cache", "build", "//...")
    expect_fetches(bazel, text, 5)
    for _ in range(3):
        bazel.run("noop_build", "build", "//...")
    bazel.run("shutdown_after_build", "shutdown")
    bazel.run(None, "info", "server_pid")
    bazel.run("noop_build_on_new_server", "build", "//...")
    bazel.expunge("expunge")

    bazel.run(None, "info", "server_pid")
    _, text = bazel.run("hit_in_contents_cache", "build", "//...")
    expect_fetches(bazel, text, 0)
    bazel.expunge("expunge")

    bazel.remote = True
    bazel.run(None, "info", "server_pid")
    _, text = bazel.run("remote_cache_upload", "build", "//...")
    expect_fetches(bazel, text, 5)
    bazel.expunge("expunge_remote")
    bazel.run(None, "info", "server_pid")
    _, text = bazel.run("remote_cache_hit", "build", "//...")
    expect_fetches(bazel, text, 0)
    if "5 remote cache hit" not in text:
        sys.exit(f"{bazel.variant}: no hits in the remote cache:\n{text}")
    bazel.expunge("expunge_remote")
    bazel.remote = False


def stop(process):
    if os.name == "nt":
        # The worker is a child of its launcher.
        subprocess.run(["taskkill", "/F", "/T", "/PID", str(process.pid)], capture_output=True)
    process.kill()


def start_worker(port):
    work = OUT / "worker"
    (work / "cas").mkdir(parents=True)
    log = open(OUT / "worker.log", "wb")
    process = subprocess.Popen(
        [WORKER, f"--listen_port={port}", f"--work_path={work}", f"--cas_path={work / 'cas'}"],
        stdout=log,
        stderr=log,
    )
    for _ in range(240):
        if process.poll() is not None:
            break
        try:
            socket.create_connection(("localhost", port), 1).close()
            return process
        except OSError:
            time.sleep(0.5)
    stop(process)
    sys.exit("the worker did not start:\n" + (OUT / "worker.log").read_text(errors="replace"))


def report():
    print("Each line: median (min to max) in seconds. pairs = neighbouring sessions where the fork was slower.")
    for step in times["fork"]:
        both = [(f, r) for f, r in zip(times["fork"][step], times["rc5"][step]) if f and r]
        if not both:
            print(f"RESULT {step}: no times")
            continue
        fork, rc5 = zip(*both)
        ratio = statistics.median(fork) / statistics.median(rc5)
        text = "  ".join(
            f"{v}={statistics.median(t):.2f} ({min(t):.2f} to {max(t):.2f}, n={len(t)})"
            for v, t in (("fork", fork), ("rc5", rc5))
        )
        slower = sum(f > r for f, r in both)
        verdict = "UNCLEAR"
        # Fewer than 2 in 10 against it happens by chance in about 1 of 50 cases.
        if ratio > 1.05 and slower >= 0.9 * len(both):
            verdict = "SLOWER"
        elif ratio < 0.95 and slower <= 0.1 * len(both):
            verdict = "FASTER"
        elif 0.95 <= ratio <= 1.05:
            verdict = "SAME"
        print(f"RESULT {step}: {text}  fork/rc5={ratio:.2f} pairs={slower}/{len(both)} {verdict}")
    for v in VARIANTS:
        print(f"RESULT expunge exit codes {v}: {dict(expunges[v])}")


def expunge_with_open_pid_file(bazel):
    """Shows what clean --expunge does while another reader has the PID file of the server open."""
    _, text = bazel.run(None, "info", "output_base")
    base = next(line for line in reversed(text.split("\n")) if str(bazel.root.name) in line).strip()
    # Like the PID file watcher of the server, open() doesn't let others delete the file on Windows.
    with open(os.path.join(base, "server", "server.pid.txt")):
        code, text = bazel.run(None, "clean", "--expunge", check=False)
    print(f"RESULT expunge with open PID file {bazel.variant}: exit={code}")
    print(text)
    bazel.run(None, "shutdown", check=False)


def main():
    with socket.socket() as s:
        s.bind(("localhost", 0))
        port = s.getsockname()[1]
    bazels = {v: Bazel(v, port) for v in VARIANTS}
    worker = start_worker(port)
    try:
        # The first session downloads modules and loads both binaries into the file cache, so it doesn't count.
        # The variants share the remote cache, so each session needs contents of its own.
        for v in VARIANTS:
            session(bazels[v], f"warmup-{v}")
            times[v].clear()
            expunges[v].clear()
        try:
            for number in range(ROUNDS):
                for i, v in enumerate(VARIANTS + VARIANTS[::-1]):
                    start = time.perf_counter()
                    session(bazels[v], f"{number}-{i}")
                    print(f"session {number}-{i} {v}: {time.perf_counter() - start:.0f} s", flush=True)
        finally:
            # A late failure must not lose the times so far.
            report()
        for v in VARIANTS:
            for step in ("noop_build", "fetch_into_contents_cache", "hit_in_contents_cache", "remote_cache_hit"):
                _, text = bazels[v].run(None, "analyze-profile", str(OUT / f"{v}-{step}.profile.gz"), check=False)
                print(f"PROFILE {v} {step}\n{text}")
            bazels[v].run(None, "shutdown")
        for v in VARIANTS:
            expunge_with_open_pid_file(bazels[v])
    finally:
        stop(worker)


main()
