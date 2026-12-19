import json, os, re, shutil, subprocess, sys, threading, time
import psutil

WIN = os.name == "nt"
ROOT = sys.argv[1].replace("\\", "/")
LOGS = os.path.abspath("logs"); os.makedirs(LOGS, exist_ok=True)
BAZEL = shutil.which("bazelisk") or shutil.which("bazel")
SDK = "Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"

def rmtree(path):
    def retry(func, p, _):
        os.chmod(p, 0o777); func(p)
    if os.path.lexists(path):
        shutil.rmtree("\\\\?\\" + os.path.abspath(path) if WIN else path, onerror=retry)

def env(config):
    e = dict(os.environ, USE_BAZEL_VERSION="9.3.2", MSYS2_ARG_CONV_EXCL="*")
    if config == "nine":
        e["BAZEL_MACOS_FRAMEWORKS"] = "AppKit,CoreFoundation,Foundation,IOKit,Metal,Python,Ruby,Security,Tk"
    elif config == "whole":
        e["BAZEL_MACOS_FRAMEWORKS"] = "*"
        e["BAZEL_MACOS_EXPERIMENTAL_INCLUDE_ALL_SDK_LIBS"] = "1"
    return e

def ob(tree): return f"{ROOT}/ob/{tree}"
def repo(tree): return f"{ob(tree)}/external/+osx+macos_sdk"

def bazel(tree, args, config="default", log=None):
    cmd = [BAZEL, "--nohome_rc", "--nosystem_rc", f"--output_base={ob(tree)}"] + args
    r = subprocess.run(cmd, cwd=f"{ROOT}/{tree}", env=env(config), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    if log:
        with open(f"{LOGS}/{log}.log", "w", encoding="utf-8") as f: f.write(" ".join(args) + "\n" + r.stdout)
    if r.returncode: print(r.stdout[-5000:]); sys.exit(f"{tree}: {args[0]} failed")
    return r.stdout

def fetch(tree, config, name):
    """Fetches the SDK with a new server and no SDK repo. Everything else is fetched already."""
    bazel(tree, ["shutdown"])
    rmtree(repo(tree))
    marker = f"{ob(tree)}/external/@+osx+macos_sdk.marker"
    if os.path.exists(marker): os.remove(marker)
    pid = int(re.findall(r"^\d+$", bazel(tree, ["info", "server_pid"]), re.M)[-1])
    server, peak, stop = psutil.Process(pid), [0, 0], threading.Event()
    def sample():
        while not stop.is_set():
            try:
                s = server.memory_info().rss
                total = s
                for c in server.children(recursive=True):
                    try: total += c.memory_info().rss
                    except psutil.Error: pass
                peak[0] = max(peak[0], s); peak[1] = max(peak[1], total)
            except psutil.Error: pass
            stop.wait(0.05)
    t = threading.Thread(target=sample, daemon=True); t.start()
    start = time.perf_counter()
    out = bazel(tree, ["fetch", "--repo=@macos_sdk", "--lockfile_mode=off", "--repo_contents_cache=",
                       f"--repository_cache={ROOT}/rc", "--curses=no", f"--profile={LOGS}/{name}.profile.gz"], config, name)
    wall = time.perf_counter() - start
    stop.set(); t.join()
    marks = [(m[0], int(m[1])) for m in re.findall(r"MARK (.+) (\d+)", out)]
    steps = {marks[i][0]: marks[i][1] - marks[i - 1][1] for i in range(1, len(marks))}
    return dict(wall=wall, rule=rule_time(f"{LOGS}/{name}.profile.gz"), server_mb=peak[0] / 1e6, tree_mb=peak[1] / 1e6, steps=steps)

def rule_time(profile):
    import gzip
    events = json.load(gzip.open(profile))["traceEvents"]
    found = [e["dur"] / 1e6 for e in events if "macos_sdk" in e.get("name", "") and "dur" in e]
    return max(found) if found else None

def disk(path):
    seen, size, links, files = set(), 0, 0, 0
    for d, dirs, names in os.walk("\\\\?\\" + os.path.abspath(path) if WIN else path):
        for n in names + dirs:
            p = os.path.join(d, n); s = os.lstat(p)
            links += os.path.islink(p)
            if n in names: files += 1
            if (s.st_dev, s.st_ino) in seen: continue
            seen.add((s.st_dev, s.st_ino))
            size += (s.st_size + 4095) // 4096 * 4096 if WIN else s.st_blocks * 512
    return dict(mb=size / 1e6, entries=files, symlinks=links)

def make_tar_variants():
    """Makes old-tar and new-tar, which take the SDK from a tar.xz of the package, with its symlinks."""
    for v in ["old", "new"]:
        shutil.copytree(f"{ROOT}/{v}", f"{ROOT}/{v}-tar", ignore=shutil.ignore_patterns(".git", "e2e", "examples"))
    subprocess.run([sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "sdk_tar.py"), ROOT, "old-tar", "new-tar"], check=True)
