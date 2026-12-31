"""Compiles Java classes in workers that share a launcher but have different tool files."""

import pathlib
import threading
import time

import pairs
import perf

bench = perf.Benchmark(__doc__)
ACTIONS = bench.size(120, 8)
CASES = {"two": 2, "eight": bench.size(8, 4), "one": 1}

bench.write("MODULE.bazel", 'module(name = "shared_launcher")\n'
            'bazel_dep(name = "rules_java", version = "10.0.0")\n')
bench.write("worker/CompileWorker.java", '''package worker;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.StringWriter;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.tools.JavaCompiler;
import javax.tools.ToolProvider;

/** Compiles one Java file per request, with the options in the tool file. */
public final class CompileWorker {
  private static final Pattern ARGUMENTS = Pattern.compile("\\"arguments\\":\\\\s*\\\\[([^\\\\]]*)\\\\]");
  private static final Pattern STRING = Pattern.compile("\\"([^\\"]*)\\"");

  public static void main(String[] args) throws Exception {
    JavaCompiler compiler = ToolProvider.getSystemJavaCompiler();
    BufferedReader requests = new BufferedReader(new InputStreamReader(System.in));
    for (String request; (request = requests.readLine()) != null; ) {
      Matcher arguments = ARGUMENTS.matcher(request);
      if (!arguments.find()) {
        continue;
      }
      List<String> values = new ArrayList<>();
      for (Matcher value = STRING.matcher(arguments.group(1)); value.find(); ) {
        values.add(value.group(1));
      }
      List<String> options = new ArrayList<>(Files.readAllLines(Path.of(values.get(0))));
      Path classes = Files.createTempDirectory("classes");
      options.addAll(List.of("-d", classes.toString()));
      StringWriter errors = new StringWriter();
      boolean ok = compiler.getTask(errors, null, null, options, null,
          compiler.getStandardFileManager(null, null, null).getJavaFileObjects(values.get(1))).call();
      Files.writeString(Path.of(values.get(2)), "compiled with " + values.get(0) + "\\n");
      System.err.print(errors);
      System.out.println("{\\"exitCode\\": " + (ok ? 0 : 1) + "}");
    }
  }
}
''')
bench.write("worker/BUILD.bazel", '''load("@rules_java//java:java_library.bzl", "java_library")

java_library(
    name = "worker",
    srcs = ["CompileWorker.java"],
    visibility = ["//visibility:public"],
)
''')
bench.write("BUILD.bazel", "")
bench.write("defs.bzl", '''
load("@rules_java//java/common:java_common.bzl", "java_common")

def _compiled_impl(ctx):
    java = ctx.toolchains["@bazel_tools//tools/jdk:runtime_toolchain_type"].java_runtime
    jar = [file for file in ctx.files._worker if file.extension == "jar"][0]
    out = ctx.actions.declare_file(ctx.label.name + ".txt")
    startup = ctx.actions.args()
    startup.add_all(["-cp", jar, "worker.CompileWorker"])
    flags = ctx.actions.args()
    flags.add_all([ctx.file.tool, ctx.file.src, out])
    flags.use_param_file("@%s", use_always = True)
    flags.set_param_file_format("multiline")
    ctx.actions.run(
        outputs = [out],
        inputs = [ctx.file.src],
        executable = java.java_executable_exec_path,
        tools = depset([jar, ctx.file.tool], transitive = [java.files]),
        arguments = [startup, flags],
        mnemonic = "SharedLauncher",
        execution_requirements = {"supports-workers": "1", "requires-worker-protocol": "json"},
    )
    return [DefaultInfo(files = depset([out]))]

compiled = rule(
    implementation = _compiled_impl,
    attrs = {
        "src": attr.label(allow_single_file = True),
        "tool": attr.label(allow_single_file = True, cfg = "exec"),
        "_worker": attr.label(default = "//worker", cfg = "exec"),
    },
    toolchains = ["@bazel_tools//tools/jdk:runtime_toolchain_type"],
)
''')
for package, tools in CASES.items():
    for tool in range(tools):
        bench.write(f"{package}/tool{tool}.txt", "-proc:none\n-Xlint:all\n")
    for i in range(ACTIONS):
        bench.write_java(f"{package}/Class{i}.java")
    bench.write(f"{package}/BUILD.bazel", f'''load("//:defs.bzl", "compiled")

[compiled(name = "class%d" % i, src = "Class%d.java" % i, tool = "tool%d.txt" % (i % {tools})) for i in range({ACTIONS})]
''')


def process_tree(pid):
    """Returns the CPU seconds of a process and its descendants, and the MB of the descendants."""
    processes = {}
    for path in pathlib.Path("/proc").glob("[0-9]*/stat"):
        try:
            fields = path.read_text().rsplit(")", 1)[1].split()
        except (FileNotFoundError, ProcessLookupError):
            continue
        processes[int(path.parent.name)] = fields
    tree = {pid}
    while added := {p for p, fields in processes.items() if int(fields[1]) in tree} - tree:
        tree |= added
    pages = sum(int(processes[p][21]) for p in tree - {pid})
    return sum(int(f) for p in tree for f in processes[p][11:15]) / pairs.TICKS, pages * 4 // 1024


def compile_all(package):
    command = ["build", "--color=no", "--curses=no", "--noshow_progress", "--show_result=0",
               "--java_runtime_version=remotejdk_21", "--tool_java_runtime_version=remotejdk_21",
               "--worker_verbose", f"//{package}/..."]

    def run(bazel):
        bazel("build", *command[1:-1], "//worker")
        bazel("clean")
        bazel("build", *command[1:-1], "//worker")
        bazel(*command, "--nobuild")
        pid = int(bazel("info", "server_pid").stdout)
        done = threading.Event()
        memory = []

        def sample():
            while not done.is_set():
                memory.append(process_tree(pid)[1])
                done.wait(0.25)

        sampler = threading.Thread(target=sample)
        cpu = process_tree(pid)[0]
        start = time.monotonic()
        sampler.start()
        try:
            log = bazel(*command).stderr
        finally:
            wall = time.monotonic() - start
            done.set()
            sampler.join()
        cpu_after, idle = process_tree(pid)
        return {"wall_s": round(wall, 3), "cpu_s": round(cpu_after - cpu, 2), "peak_mb": max(*memory, idle),
                "idle_mb": idle, "started": log.count("Created new non-sandboxed singleplex SharedLauncher"),
                "changed": log.count("files have changed on disk")}
    return run


for package, tools in CASES.items():
    bench.case(f"{ACTIONS} compile actions, {tools} tool{'s' if tools > 1 else ''}", compile_all(package),
               "changed" if tools > 1 else None)
bench.finish({"started": "workers started", "changed": "workers stopped for changed files"}, {
    "wall_s": perf.LABELS["wall_s"],
    "cpu_s": "CPU of the server and its workers, s",
    "peak_mb": "peak memory of the workers, MB",
    "idle_mb": "memory of the workers after the build, MB",
})
