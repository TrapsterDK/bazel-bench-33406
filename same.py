"""Checks that each path that led to a file still does, with the same content: same.py <root>"""
from common import *
import hashlib

def files(top):
    found = {}
    def walk(path, real_parents):
        for e in os.scandir(path):
            rel = os.path.relpath(e.path, top)
            if not os.path.exists(e.path): continue  # A symlink to something that isn't selected.
            if os.path.isdir(e.path):
                real = os.path.realpath(e.path)
                # A symlink to a directory above it has no end.
                if e.is_symlink() and any((p + os.sep).startswith(real + os.sep) for p in real_parents): continue
                walk(e.path, real_parents + [real])
            else: found[rel] = hashlib.sha256(open(e.path, "rb").read()).hexdigest()
    walk(top, [os.path.realpath(top)])
    return found

for t in ["old", "new"]: fetch(t, "default", f"warm-{t}")
make_tar_variants()
for config in ["default", "nine", "whole"]:
    for suffix in ["", "-tar"]:
        for t in ["old", "new"]: fetch(t + suffix, config, f"{config}-{t}{suffix}")
        a, b = (files(repo(t + suffix) + "/sysroot") for t in ["old", "new"])
        left = [os.path.relpath(os.path.join(d, n), repo("new" + suffix)) for d, ds, fs in os.walk(repo("new" + suffix)) for n in ds + fs if os.path.islink(os.path.join(d, n))]
        print(config, suffix or "-pkg", "files:", len(a), len(b), "same:", a == b, "symlinks left:", left,
              "old disk:", disk(repo("old" + suffix)), "new disk:", disk(repo("new" + suffix)), flush=True)
        if a != b:
            print(sorted(set(a.items()) ^ set(b.items()))[:40]); sys.exit(1)
        for t in ["old", "new"]: bazel(t + suffix, ["shutdown"])
