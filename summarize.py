"""Summarizes the artifacts of the bench workflow into Markdown.

Usage: python3 summarize.py <dir with the downloaded artifacts>
"""

import csv
import glob
import gzip
import json
import os
import statistics
import sys
from collections import defaultdict

root = sys.argv[1]


def med(xs):
    return statistics.median(xs) if xs else float("nan")


def rows(path):
    with open(path, newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def size_name(b):
    b = int(b)
    for unit, n in (("MB", 1 << 20), ("KB", 1 << 10)):
        if b >= n:
            return "%d %s" % (b // n, unit)
    return "%d B" % b


# ---------------------------------------------------------------- microbench
micro = []
for p in sorted(glob.glob(os.path.join(root, "micro-*", "micro.tsv"))):
    micro += rows(p)
if micro:
    print("## Microbench: microseconds per file (median over rounds)\n")
    print("Create = Files.createLink / Files.copy(REPLACE_EXISTING, COPY_ATTRIBUTES) / "
          "Files.createSymbolicLink; delete = Files.delete. Diff = median over rounds of the "
          "same-round difference against the hard link.\n")
    by = defaultdict(lambda: defaultdict(list))
    rounds = defaultdict(dict)
    for r in micro:
        k = (r["label"], int(r["size"]), int(r["count"]))
        n = int(r["count"])
        c, d = int(r["create_ns"]) / 1e3 / n, int(r["delete_ns"]) / 1e3 / n
        by[k][r["arm"]].append((c, d))
        rounds[k + (int(r["round"]),)][r["arm"]] = (c, d)
    print("| runner / Defender | size | files | rounds | link create | link delete | copy create "
          "| copy delete | symlink create | symlink delete | copy-link create diff "
          "| copy-link delete diff | symlink-link create diff |")
    print("|---|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|--:|")
    for k in sorted(by):
        arms = by[k]

        def cell(arm, i):
            v = [x[i] for x in arms.get(arm, [])]
            return "%.1f" % med(v) if v else "-"

        def diff(arm, i):
            v = [rd[arm][i] - rd["link"][i] for kk, rd in rounds.items()
                 if kk[:3] == k and arm in rd and "link" in rd]
            return "%+.1f" % med(v) if v else "-"

        print("| %s | %s | %d | %d | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            k[0], size_name(k[1]), k[2], len(arms.get("link", [])),
            cell("link", 0), cell("link", 1), cell("copy", 0), cell("copy", 1),
            cell("symlink", 0), cell("symlink", 1),
            diff("copy", 0), diff("copy", 1), diff("symlink", 0)))
    print()

for p in sorted(glob.glob(os.path.join(root, "micro-*", "probe.txt"))):
    print("## Probe: %s\n" % os.path.basename(os.path.dirname(p)))
    print("```")
    print(open(p, encoding="utf-8", errors="replace").read().strip())
    for extra in ("ctime.txt",):
        q = os.path.join(os.path.dirname(p), extra)
        if os.path.exists(q):
            print(open(q, encoding="utf-8", errors="replace").read().strip())
    print("```\n")

# ---------------------------------------------------------------- real build


def profile_sums(path):
    """Sums the durations (ms) and counts of the sandbox events of one --profile file."""
    try:
        with gzip.open(path, "rt", encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return {}
    events = data["traceEvents"] if isinstance(data, dict) else data
    out = defaultdict(lambda: [0.0, 0])
    for e in events:
        n = e.get("name", "")
        if e.get("ph") == "X" and (n.startswith("sandbox.") or n.startswith("trashPath.")):
            out[n][0] += e.get("dur", 0) / 1e3
            out[n][1] += 1
    return out


for d in sorted(glob.glob(os.path.join(root, "real-*"))):
    builds = os.path.join(d, "builds.tsv")
    if not os.path.exists(builds):
        continue
    label = os.path.basename(d)[len("real-"):]
    b = rows(builds)
    spawns = rows(os.path.join(d, "spawns.tsv"))
    per = defaultdict(dict)  # (arm, round) -> metrics
    for r in b:
        k = (r["arm"], r["round"])
        per[k].update(build_s=float(r["build_s"]), noop_s=float(r["noop_s"]),
                      ro=int(r["ro_jars"]), rw=int(r["rw_jars"]))
        # Columns added later; older runs don't have them.
        for col in ("noop_hits", "noop2_s", "noop2_hits"):
            if r.get(col):
                per[k][col] = float(r[col])
        prof = profile_sums(os.path.join(d, "prof-%s-%s.json.gz" % k))
        per[k]["inputs_ms"] = prof.get("sandbox.createInputs", [0, 0])[0]
        per[k]["delete_ms"] = prof.get("sandbox.delete", [0, 0])[0]
        per[k]["trash_ms"] = prof.get("trashPath.deleteTree", [0, 0])[0]
    sp = defaultdict(list)
    for s in spawns:
        if s["runner"] == "hardlink-sandbox":
            sp[(s["arm"], s["round"])].append(s)
    for k, ss in sp.items():
        per[k]["spawns"] = len(ss)
        per[k]["setup_sum_s"] = sum(float(s["setup_ms"]) for s in ss) / 1e3
        per[k]["setup_med_ms"] = med([float(s["setup_ms"]) for s in ss])
        per[k]["total_sum_s"] = sum(float(s["total_ms"]) for s in ss) / 1e3
        per[k]["input_mb"] = sum(float(s["input_mb"]) for s in ss)
        per[k]["inputs"] = sum(int(s["inputs"]) for s in ss)
    metrics = [
        ("build_s", "build wall time (s)"),
        ("setup_sum_s", "sum of spawn setup time (s)"),
        ("setup_med_ms", "per-spawn setup time (ms)"),
        ("inputs_ms", "sum of sandbox.createInputs (ms)"),
        ("delete_ms", "sum of sandbox.delete (ms)"),
        ("trash_ms", "sum of background trashPath.deleteTree (ms)"),
        ("total_sum_s", "sum of spawn total time (s)"),
        ("noop_s", "no-op rebuild wall time (s)"),
        ("noop_hits", "actions checked against the action cache in that no-op"),
        ("noop2_s", "second no-op rebuild wall time (s)"),
        ("noop2_hits", "actions checked against the action cache in the second no-op"),
    ]
    rounds_ = sorted({k[1] for k in per}, key=int)
    print("## Path mapped Java build: %s (%d rounds)\n" % (label, len(rounds_)))
    some = per.get(("link", rounds_[0]), {}) if rounds_ else {}
    print("hardlink-sandbox spawns per build: %s, staged inputs per build: %s (%.0f MB)\n" % (
        some.get("spawns"), some.get("inputs"), some.get("input_mb", 0)))
    print("| metric | hard link (median) | copy fallback (median) | copy - link (median of pairs) |")
    print("|---|--:|--:|--:|")
    for m, name in metrics:
        lv = [per[("link", r)][m] for r in rounds_ if m in per[("link", r)]]
        cv = [per[("copy", r)][m] for r in rounds_ if m in per[("copy", r)]]
        dv = [per[("copy", r)][m] - per[("link", r)][m] for r in rounds_
              if m in per[("copy", r)] and m in per[("link", r)]]
        print("| %s | %.2f | %.2f | %+.2f |" % (name, med(lv), med(cv), med(dv)))
    for arm in ("link", "copy"):
        ro = [per[(arm, r)]["ro"] for r in rounds_ if "ro" in per[(arm, r)]]
        rw = [per[(arm, r)]["rw"] for r in rounds_ if "rw" in per[(arm, r)]]
        print("\n%s arm: .jar outputs read-only / writable after the build (median): %s / %s" % (
            arm, med(ro), med(rw)), end="")
    print("\n")
    for arm in ("link", "copy"):
        q = os.path.join(d, "sandbox-%s.txt" % arm)
        if os.path.exists(q):
            print("%s arm, kept sandbox: %s\n" % (arm, open(q).read().strip().replace("\n", "; ")))
