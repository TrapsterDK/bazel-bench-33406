"""Reads the logs of scalac-path-mapping-bench.sh and checks the limits."""

import json
import math
import os
import re
import statistics
import sys

CASES = {"first": "first build, flag", "second": "second build, flag", "plain": "first build, no flag"}


def hits(path):
    decoder = json.JSONDecoder()
    with open(path) as f:
        text = f.read()
    pos = hit = total = 0
    while pos < len(text):
        if text[pos].isspace():
            pos += 1
            continue
        spawn, pos = decoder.raw_decode(text, pos)
        if spawn.get("mnemonic") == "Scalac":
            total += 1
            hit += bool(spawn.get("cacheHit"))
    print(hit, total)


def load(logs, pair, side, case):
    base = os.path.join(logs, f"{pair}.{side}.{case}")
    with open(base + ".time") as f:
        wall, ticks = map(int, f.read().split())
    with open(base) as f:
        log = f.read()
    return {
        "wall": wall / 1000,
        "cpu": ticks / os.sysconf("SC_CLK_TCK"),
        "workers": len(re.findall(r"Created new .*Scalac.* worker", log)),
        "rejected": len(re.findall(r"Scalac .*can no longer be used", log)),
    }


def pair(logs, number):
    for case in CASES:
        row = [f"pair {number} {case}"]
        for side in ("before", "after"):
            r = load(logs, number, side, case)
            row.append(f"{side} {r['wall']:.1f}s cpu {r['cpu']:.0f}s workers {r['workers']} rejected {r['rejected']}")
        print(" | ".join(row), flush=True)


def spread(values):
    return f"{statistics.median(values):.1f} ({min(values):.1f}-{max(values):.1f})"


def report(logs, pairs):
    ratios = {}
    lines = ["| build | value | before, median (range) | after, median (range) | after/before, median (range) |", "| --- | --- | --- | --- | --- |"]
    for case, title in CASES.items():
        sides = {s: [load(logs, i, s, case) for i in range(pairs)] for s in ("before", "after")}
        for key in ("wall", "cpu", "workers", "rejected"):
            before, after = ([r[key] for r in sides[s]] for s in ("before", "after"))
            quotient = ""
            if key in ("wall", "cpu"):
                r = ratios[case, key] = [a / b for a, b in zip(after, before)]
                quotient = f"{statistics.median(r):.3f} ({min(r):.3f}-{max(r):.3f})"
            lines.append(f"| {title} | {key} | {spread(before)} | {spread(after)} | {quotient} |")
    for name, suffix in (("Scalac hits, second build", "second.hits"), ("disk cache, MB", "cache")):
        cells = []
        for side in ("before", "after"):
            values = [open(os.path.join(logs, f"{i}.{side}.{suffix}")).read().split() for i in range(pairs)]
            cells.append(", ".join(sorted({" of ".join(v) for v in values})))
        lines.append(f"| {name} | | {cells[0]} | {cells[1]} | |")

    restarts = sum(load(logs, i, "after", case)["rejected"] for i in range(pairs) for case in CASES)
    faster = sum(r <= 0.8 for r in ratios["second", "wall"])
    first = statistics.median(ratios["first", "wall"])
    plain = statistics.median(ratios["plain", "wall"])
    checks = [
        (faster >= math.ceil(0.9 * pairs), f"second build at least 20% faster in {faster} of {pairs} pairs, limit 9 of 10"),
        (first <= 1.05, f"first build with the flag: ratio {first:.3f}, limit 1.05"),
        (plain <= 1.05, f"first build without the flag: ratio {plain:.3f}, limit 1.05"),
        (restarts == 0, f"{restarts} Scalac workers stopped because their files changed, limit 0"),
    ]
    lines += [""] + [f"{'PASS' if ok else 'FAIL'}: {text}" for ok, text in checks]
    text = "\n".join(lines)
    print(text)
    if "GITHUB_STEP_SUMMARY" in os.environ:
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write(text + "\n")
    return all(ok for ok, _ in checks)


if __name__ == "__main__":
    if sys.argv[1] == "hits":
        hits(sys.argv[2])
    elif sys.argv[1] == "pair":
        pair(sys.argv[2], sys.argv[3])
    elif not report(sys.argv[2], int(sys.argv[3])):
        sys.exit(1)
