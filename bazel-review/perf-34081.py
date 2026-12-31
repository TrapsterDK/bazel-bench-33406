"""Builds with a remote cache, without its outputs, and with alternatives in --remote_download_regex."""

import atexit
import re
import socket
import subprocess
import time

import perf

bench = perf.Benchmark(__doc__, 20)
PACKAGES = bench.size(200, 4)
ACTIONS = 40
SPAWNS = PACKAGES * ACTIONS
EXTENSIONS = ["o", "d", "dwo"]
NULL_BUILDS = 10
PORT = 8980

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

bench.write("MODULE.bazel", 'module(name = "remote_outputs")\n')
bench.write("BUILD.bazel", "")
bench.write("objects.bzl", f'''
def _impl(ctx):
    files = []
    for i in range({ACTIONS}):
        outs = [
            ctx.actions.declare_file("_objs/%s/module_%d.%s" % (ctx.label.name, i, extension))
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
for i in range(PACKAGES):
    bench.write(f"services/area{i % 10}/component{i}/src/main/BUILD.bazel",
                'load("//:objects.bzl", "objects")\n\nobjects(name = "library")\n')

COMMAND = [
    "build", "--color=no", "--curses=no", "--noshow_progress", "--show_result=0", "--jobs=50",
    f"--remote_cache=http://127.0.0.1:{PORT}", "--remote_download_outputs=minimal",
    r"--remote_download_regex=.*/testlogs/.*|.*\.coverage_sources\.txt", "//services/...",
]
FRAMES = ["RemoteOutputChecker", "java.util.regex."]
primed = set()


def prepare(bazel):
    if not primed:
        bazel(*COMMAND, "--spawn_strategy=local")
        primed.add(True)
    bazel("clean")
    bazel(*COMMAND, "--nobuild")


def from_cache(bazel):
    prepare(bazel)
    result, log = bazel.warm(*COMMAND)
    hits = re.search(r"([\d,]+) remote cache hit", log)
    if not hits or int(hits[1].replace(",", "")) < SPAWNS:
        raise SystemExit(f"not everything came from the remote cache:\n{log[-3000:]}")
    if any(bazel.output_base.glob("execroot/_main/bazel-out/*/bin/services/area0/component0/**/*.o")):
        raise SystemExit("outputs were downloaded")
    return result


def null_builds(bazel):
    bazel(*COMMAND)
    runs = [bazel.warm(*COMMAND)[0] for _ in range(NULL_BUILDS)]
    return {key: round(sum(run[key] for run in runs), 3) for key in runs[0]}


def count_from_cache(bazel):
    prepare(bazel)
    return bazel.samples(FRAMES, *COMMAND)


def count_null_builds(bazel):
    bazel(*COMMAND)
    runs = [bazel.samples(FRAMES, *COMMAND) for _ in range(NULL_BUILDS)]
    return {key: sum(run[key] for run in runs) for key in runs[0]}


bench.case(f"{SPAWNS} remote cache hits with {len(EXTENSIONS)} outputs each", from_cache, "samples",
           count_from_cache)
bench.case(f"{NULL_BUILDS} builds with nothing to do, {SPAWNS * len(EXTENSIONS)} remote outputs", null_builds,
           None, count_null_builds)
bench.finish({"samples": "CPU samples in the regex engine for remote outputs",
              "all_samples": "all CPU samples"},
             {key: perf.LABELS[key] for key in ("wall_s", "server_cpu_s")})
