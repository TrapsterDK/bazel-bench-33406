"""Builds with a remote cache, without its outputs, and with --remote_download_regex."""

import atexit
import re
import socket
import subprocess
import time

ACTIONS = 40
EXTENSIONS = ["o", "d", "dwo"]
NULL_BUILDS = 10
PORT = 8980
FRAMES = ["RemoteOutputChecker", "java.util.regex."]


def start_cache(bench):
    cache = bench.out / "remote-cache"
    cache.mkdir()
    config = bench.out / "nginx.conf"
    config.write_text(f"""
daemon off;
pid {bench.out}/nginx.pid;
error_log {bench.out}/nginx.log;
events {{ worker_connections 1024; }}
http {{
  access_log off;
  client_body_temp_path {bench.out}/nginx-body;
  proxy_temp_path {bench.out}/nginx-proxy;
  fastcgi_temp_path {bench.out}/nginx-fastcgi;
  uwsgi_temp_path {bench.out}/nginx-uwsgi;
  scgi_temp_path {bench.out}/nginx-scgi;
  server {{
    listen 127.0.0.1:{PORT};
    client_max_body_size 0;
    root {cache};
    location / {{
      dav_methods PUT;
      create_full_put_path on;
    }}
  }}
}}
""")
    nginx = subprocess.Popen(["nginx", "-c", config])
    atexit.register(nginx.wait)
    atexit.register(nginx.terminate)
    for _ in range(100):
        try:
            socket.create_connection(("127.0.0.1", PORT)).close()
            break
        except ConnectionRefusedError:
            time.sleep(0.1)
    if nginx.poll() is not None:
        raise SystemExit("nginx did not start:\n" + (bench.out / "nginx.log").read_text())


def write_workspace(bench, packages, below_testlogs):
    bench.write("MODULE.bazel", 'module(name = "remote_outputs")\n')
    bench.write("BUILD.bazel", "")
    bench.write("objects.bzl", f'''
def _impl(ctx):
    files = []
    for i in range({ACTIONS}):
        directory = "testlogs" if i < {below_testlogs} else "_objs"
        outs = [
            ctx.actions.declare_file("%s/%s/module_%d.%s" % (directory, ctx.label.name, i, extension))
            for extension in {EXTENSIONS!r}
        ]
        ctx.actions.run_shell(
            outputs = outs,
            command = "for out; do echo $out > $out; done",
            arguments = [out.path for out in outs],
            mnemonic = "Object",
        )
        files += outs
    return [DefaultInfo(files = depset(files))]

objects = rule(implementation = _impl)
''')
    for i in range(packages):
        bench.write(f"services/area{i % 10}/component{i}/src/main/BUILD.bazel",
                    'load("//:objects.bzl", "objects")\n\nobjects(name = "library")\n')


def run(bench, patterns, below_testlogs=0):
    """Measures each entry of patterns, which maps a label to the regexes and to whether the change
    has to be visible in every CPU profile. No regex may match an output, of which each package has
    the ones of below_testlogs actions in a directory testlogs."""
    packages = bench.size(200, 4)
    spawns = packages * ACTIONS
    start_cache(bench)
    write_workspace(bench, packages, below_testlogs)
    primed = set()

    def measure(label, regexes, visible):
        command = [
            "build", "--color=no", "--curses=no", "--noshow_progress", "--show_result=0", "--jobs=50",
            f"--remote_cache=http://127.0.0.1:{PORT}", "--remote_download_outputs=minimal",
            *(f"--remote_download_regex={regex}" for regex in regexes), "//services/...",
        ]

        def prepare(bazel):
            if not primed:
                bazel(*command, "--spawn_strategy=local")
                primed.add(True)
            bazel("clean")
            bazel(*command, "--nobuild")

        def from_cache(bazel):
            prepare(bazel)
            result, log = bazel.warm(*command)
            hits = re.search(r"([\d,]+) remote cache hit", log)
            if not hits or int(hits[1].replace(",", "")) < spawns:
                raise SystemExit(f"not everything came from the remote cache:\n{log[-3000:]}")
            if any(bazel.output_base.glob("execroot/_main/bazel-out/*/bin/services/area0/component0/**/*.o")):
                raise SystemExit("outputs were downloaded")
            return result

        def null_builds(bazel):
            bazel(*command)
            runs = [bazel.warm(*command)[0] for _ in range(NULL_BUILDS)]
            return {key: round(sum(run[key] for run in runs), 3) for key in runs[0]}

        def count_from_cache(bazel):
            prepare(bazel)
            return bazel.samples(FRAMES, *command)

        def count_null_builds(bazel):
            bazel(*command)
            runs = [bazel.samples(FRAMES, *command) for _ in range(NULL_BUILDS)]
            return {key: sum(run[key] for run in runs) for key in runs[0]}

        bench.case(f"{label}{spawns} remote cache hits with {len(EXTENSIONS)} outputs each", from_cache,
                   "samples" if visible else None, count_from_cache)
        bench.case(f"{label}{NULL_BUILDS} builds with nothing to do, {spawns * len(EXTENSIONS)} remote outputs",
                   null_builds, None, count_null_builds)

    for label, (regexes, visible) in patterns.items():
        measure(label, regexes, visible)
