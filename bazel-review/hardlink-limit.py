"""Builds path-mapped actions that share one large tool under several names and watches the disk.

Usage: hardlink-limit.py <label> <bazel.exe> <shared|distinct> <actions>
"""
import collections
import os
import shutil
import subprocess
import sys
import threading
import time

label, bazel, mode, actions = sys.argv[1], os.path.abspath(sys.argv[2]), sys.argv[3], int(sys.argv[4])
NAMES = 12
TOOL_MB = 100
SMALL = 1500
drive = "D:/" if os.path.isdir("D:/") else "C:/"
base = f"{drive}hl/{label}"
ws, root = f"{base}/ws", f"{base}/root"
os.makedirs(f"{ws}/pkg/small")

SOURCE = """
using System; using System.IO; using System.Threading;
class Tool { static void Main(string[] a) { Thread.Sleep(int.Parse(a[1])); File.WriteAllText(a[0], a[2]); } }
"""
with open(f"{base}/tool.cs", "w") as f:
    f.write(SOURCE)
subprocess.run(
    [r"C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe", "/nologo", "/out:tool.exe", "tool.cs"],
    cwd=base, check=True)
with open(f"{base}/tool.exe", "ab") as f:
    f.write(os.urandom(1 << 20) * TOOL_MB)
tool_size = os.path.getsize(f"{base}/tool.exe")
for i in range(NAMES):
    name = f"{ws}/pkg/tool{i}.exe"
    if mode == "shared" and i:
        os.link(f"{ws}/pkg/tool0.exe", name)
    else:
        shutil.copyfile(f"{base}/tool.exe", name)
for i in range(SMALL):
    with open(f"{ws}/pkg/small/{i}.txt", "w") as f:
        f.write(str(i))
with open(f"{ws}/MODULE.bazel", "w"):
    pass
with open(f"{ws}/pkg/defs.bzl", "w") as f:
    f.write('''
def _impl(ctx):
    out = ctx.actions.declare_file(ctx.label.name + ".out")
    args = ctx.actions.args()
    args.add(out)
    args.add("1000")
    args.add(ctx.label.name)
    ctx.actions.run(
        outputs = [out],
        inputs = ctx.files.srcs,
        executable = ctx.file.tool,
        arguments = [args],
        mnemonic = "HardLinkRepro",
        execution_requirements = {"supports-path-mapping": "", "no-cache": ""},
    )
    return [DefaultInfo(files = depset([out]))]

repro = rule(_impl, attrs = {
    "srcs": attr.label_list(allow_files = True),
    "tool": attr.label(allow_single_file = True),
})
''')
with open(f"{ws}/pkg/BUILD", "w") as f:
    f.write(f'''load(":defs.bzl", "repro")
[repro(
    name = "a%d" % i,
    srcs = glob(["*.exe", "small/*.txt"]),
    tool = "tool0.exe",
) for i in range({actions})]
''')

start_used = shutil.disk_usage(drive).used
stop = threading.Event()
peak = collections.Counter()


def sandbox_dir():
    for d in os.listdir(root) if os.path.isdir(root) else []:
        if os.path.isdir(f"{root}/{d}/sandbox"):
            return f"{root}/{d}/sandbox"
    return None


def sample():
    links = os.stat(f"{ws}/pkg/tool0.exe").st_nlink
    n = collections.Counter()
    box = sandbox_dir()
    for where, top in (("live", f"{box}/hardlink-sandbox"), ("trash", f"{box}/_moved_trash_dir")):
        if box is None or not os.path.isdir(top):
            continue
        for tree in os.listdir(top):
            n[where + "_trees"] += 1
            for d, _, fs in os.walk(f"{top}/{tree}"):
                for name in fs:
                    if name.startswith("tool"):
                        try:
                            if os.stat(f"{d}/{name}").st_nlink == 1:
                                n[where + "_copies"] += 1
                        except OSError:
                            pass
    used = (shutil.disk_usage(drive).used - start_used) / 1e9
    copies = (n["live_copies"] + n["trash_copies"]) * tool_size / 1e9
    now = {"used_gb": used, "copies_gb": copies, "links": links, **n}
    for k, v in now.items():
        peak[k] = max(peak[k], v)
    print(f"SAMPLE {label} t={time.time() - t0:.0f}s used=+{used:.1f}GB copies={copies:.1f}GB "
          f"unexplained={used - copies:.1f}GB links={links} live={n['live_trees']} trash={n['trash_trees']} "
          f"live_copies={n['live_copies']} trash_copies={n['trash_copies']}", flush=True)


def watch(proc):
    while not stop.is_set():
        try:
            sample()
        except OSError as e:
            print("SAMPLE failed", type(e).__name__, flush=True)
        if shutil.disk_usage(drive).free < 15e9:
            print(f"STOP {label}: less than 15 GB free", flush=True)
            proc.kill()
            return
        stop.wait(5)


startup = [bazel, "--nohome_rc", "--nosystem_rc", f"--output_user_root={root}"]
t0 = time.time()
proc = subprocess.Popen(
    startup + ["build", "--experimental_output_paths=strip", "--color=no", "--curses=no", "--jobs=16",
               "--local_resources=cpu=16", "--strategy=HardLinkRepro=hardlink-sandbox",
               "--show_progress_rate_limit=30", "--lockfile_mode=off",
               f"--profile={base}/profile.gz", "//pkg:all"], cwd=ws)
watcher = threading.Thread(target=watch, args=(proc,))
watcher.start()
code = proc.wait()
wall = time.time() - t0
stop.set()
watcher.join()
print(f"RESULT {label} exit={code} wall={wall:.0f}s peak_used=+{peak['used_gb']:.1f}GB "
      f"peak_links={peak['links']} peak_trash_trees={peak['trash_trees']} "
      f"peak_copies={peak['live_copies'] + peak['trash_copies']}", flush=True)
# Without copies the run only counts if the tool really had about as many links as NTFS allows.
ok = code == 0 and peak["links"] >= 1000 and peak["live_copies"] + peak["trash_copies"] == 0
print(f"RESULT {label} limit_reached_without_copies={ok}", flush=True)
for _ in range(4):
    time.sleep(10)
    sample()
failed = collections.Counter()
for d in os.listdir(root):
    log = f"{root}/{d}/java.log"
    if os.path.exists(log):
        with open(log, errors="replace") as f:
            lines = f.read().splitlines()
        for i, line in enumerate(lines):
            if "Failed to delete tree" in line or "Failed to rename" in line:
                failed["deletions"] += 1
                if failed["deletions"] <= 3:
                    print("LOG", line[:300], "|", " | ".join(lines[i + 1:i + 3])[:400])
print(f"RESULT {label} failed_deletions_or_renames={failed['deletions']}", flush=True)
subprocess.run(startup + ["shutdown"], cwd=ws)
time.sleep(5)
sample()
shutil.rmtree(base, ignore_errors=True)
sys.exit(0 if ok else 1)
