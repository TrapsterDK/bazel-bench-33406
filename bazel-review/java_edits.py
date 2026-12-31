"""Builds Java libraries, then builds them again after small edits. Works on Windows."""

import threading
import time

import psutil

CLASSES = 5
PHASES = {
    "clean": "clean build",
    "api1": "API change that all libraries see",
    "api2": "second API change",
    "leaf": "change in one library nobody uses",
}
METRICS = {
    "wall_s": "wall time, s",
    "cpu_s": "CPU of the machine, s",
    "peak_mb": "peak memory of the server and its workers, MB",
    "written_mb": "written by the server, MB",
    "disk_mb": "peak disk use above that of the start, MB",
}


def tree_memory_mb(pid):
    server = psutil.Process(pid)
    total = 0
    for process in [server, *server.children(recursive=True)]:
        try:
            total += process.memory_info().rss
        except psutil.NoSuchProcess:
            pass
    return total // 2**20


class JavaEdits:
    def __init__(self, bench, libraries, phases):
        self.bench = bench
        self.libraries = libraries
        self.phases = phases
        self.version = 0
        self.command = ["build", "--color=no", "--curses=no", "--noshow_progress", "--show_result=0",
                        "--java_runtime_version=remotejdk_21", "--worker_verbose"]
        bench.write("MODULE.bazel", 'module(name = "java_edits")\n'
                    'bazel_dep(name = "rules_java", version = "10.0.0")\n')
        self.write_library("api", [])
        self.write_api()
        for i in range(libraries):
            dep = [f"pkg{i - 10}"] if i >= 10 else []
            self.write_library(f"pkg{i}", ["api", *dep])
            for number in range(CLASSES):
                bench.write_java(f"java/pkg{i}/Class{number}.java",
                                 ["api.Api.VERSION", *(f"{name}.Class1.value0()" for name in dep)])

    def write_library(self, name, deps):
        self.bench.write(f"java/{name}/BUILD.bazel", f'''load("@rules_java//java:java_library.bzl", "java_library")

java_library(
    name = "{name}",
    srcs = glob(["*.java"]),
    visibility = ["//visibility:public"],
    deps = {[f"//java/{dep}" for dep in deps]},
)
''')

    def write_api(self):
        self.bench.write("java/api/Api.java", "package api;\n\npublic final class Api {\n"
                         f"  public static final int VERSION = {self.version};\n}}\n")

    def edit(self, phase):
        self.version += 1
        if phase.startswith("api"):
            self.write_api()
        elif phase == "leaf":
            self.bench.write_java(f"java/pkg{self.libraries - 1}/Class0.java", ["api.Api.VERSION"],
                                  self.version)

    def build(self, bazel, pid, flags):
        done = threading.Event()
        memory = []
        disk = []

        def sample():
            while not done.is_set():
                memory.append(tree_memory_mb(pid))
                disk.append(psutil.disk_usage(str(self.bench.out)).used)
                done.wait(0.5)

        sampler = threading.Thread(target=sample)
        disk_before = psutil.disk_usage(str(self.bench.out)).used
        server = psutil.Process(pid)
        written = server.io_counters().write_bytes
        cpu = psutil.cpu_times()
        start = time.monotonic()
        sampler.start()
        try:
            log = bazel(*self.command, *flags, "//java/...").stderr
        finally:
            wall = time.monotonic() - start
            cpu_after = psutil.cpu_times()
            done.set()
            sampler.join()
        return {
            "wall_s": round(wall, 3),
            "cpu_s": round(cpu_after.user + cpu_after.system - cpu.user - cpu.system, 2),
            "peak_mb": max(memory),
            "written_mb": (server.io_counters().write_bytes - written) // 2**20,
            "disk_mb": (max(disk) - disk_before) // 2**20,
            "started": log.count("Created new "),
        }

    def measure(self, bazel, *flags):
        """Builds all phases. The keys of the result start with the name of the phase."""
        bazel("clean")
        pid = int(bazel("info", "server_pid").stdout)
        bazel(*self.command, *flags, "--nobuild", "//java/...")
        result = {}
        for phase in self.phases:
            self.edit(phase)
            result.update({f"{phase}_{key}": value for key, value in self.build(bazel, pid, flags).items()})
        time.sleep(2)
        result["idle_mb"] = tree_memory_mb(pid)
        return result

    def counts(self):
        return {f"{phase}_started": f"workers started, {PHASES[phase]}" for phase in self.phases}

    def labels(self, *metrics):
        return {f"{phase}_{key}": f"{METRICS[key]}, {PHASES[phase]}"
                for phase in self.phases for key in metrics}
