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
    t = threading.Thread(target=sample); t.start()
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

def bsdtar(tree):
    import glob
    return glob.glob(f"{ob(tree)}/external/*bsd_tar_toolchains_*/tar*")[0]

def make_tar_variants():
    """Makes a tar.xz of the SDK, with its symlinks, and trees that use it."""
    import hashlib, glob, struct
    pkg = [p for p in glob.glob(f"{ROOT}/rc/content_addressable/sha256/debe353b*/file")][0]
    pkgutil = glob.glob(f"{ob('new')}/external/*toolchain-extra-prebuilts-*/bin/pkgutil*")[0]
    work = f"{ROOT}/mk"; os.makedirs(work)
    subprocess.run([pkgutil, "--include", "Payload", "--expand", pkg, work + "/x"], check=True)
    data = open(work + "/x/Payload", "rb").read()
    i = 12
    with open(work + "/payload", "wb") as f:
        while i < len(data):
            n = struct.unpack(">Q", data[i + 8:i + 16])[0]
            f.write(data[i + 16:i + 16 + n]); i += 16 + n
    tar = f"{ROOT}/sdk.tar.xz"
    subprocess.run([bsdtar("new"), "-cJf", tar, "--options=xz:compression-level=1", "--strip-components", "5",
                    "--include", SDK + "/*", "@" + work + "/payload"], check=True)
    rmtree(work)
    sha = hashlib.sha256(open(tar, "rb").read()).hexdigest()
    print("sdk.tar.xz", os.path.getsize(tar), sha)
    for v in ["old", "new"]:
        shutil.copytree(f"{ROOT}/{v}", f"{ROOT}/{v}-tar", ignore=shutil.ignore_patterns(".git"))
        p = f"{ROOT}/{v}-tar/MODULE.bazel"
        s = open(p, encoding="utf-8").read()
        a = s.index("osx.from_archive("); b = s.index("\n)\n", a) + 3
        s = s[:a] + f'''osx.from_archive(
    sha256 = "{sha}",
    strip_prefix = "MacOSX26.5.sdk",
    type = "tar.xz",
    urls = ["file:///{tar.lstrip('/')}"],
)
''' + s[b:]
        open(p, "w", encoding="utf-8", newline="\n").write(s)
