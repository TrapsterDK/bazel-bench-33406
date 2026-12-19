"""Times fetching the SDK: bench.py <root> <rounds> <whole rounds>"""
from common import *
from statistics import median
rounds, whole = int(sys.argv[2]), int(sys.argv[3])
results = []
def run(tree, config, round, kind="time"):
    r = fetch(tree, config, f"{kind}-{config}-{tree}-{round}")
    r.update(tree=tree, config=config, round=round, kind=kind)
    if round == 0: r["disk"] = disk(repo(tree))
    results.append(r); print(json.dumps(r), flush=True)
    json.dump(results, open(f"{LOGS}/results.json", "w"), indent=1)

def series(trees, config, n, kind="time"):
    for i in range(n):
        k = i % len(trees)
        for tree in (trees[k:] + trees[:k]) if i // len(trees) % 2 == 0 else reversed(trees[k:] + trees[:k]):
            run(tree, config, i, kind)
        for tree in trees: bazel(tree, ["shutdown"])

pkg, tar = ["old", "pr1081", "new", "dx"], ["old-tar", "new-tar"]
for t in pkg: fetch(t, "default", f"warm-{t}")
make_tar_variants()
for t in tar: fetch(t, "default", f"warm-{t}")
series(pkg, "default", rounds)
series(tar, "default", rounds)
if whole:
    # The rules_dx patch fails on the whole SDK, on a symlink that leads to nothing.
    series(pkg[:3], "whole", whole); series(tar, "whole", whole)
for t in pkg[:3]: subprocess.run([sys.executable, "mark.py", f"{ROOT}/{t}", t], check=True)
series(pkg[:3], "default", 7, "steps")
series(pkg[:3], "whole", 3, "steps")

lines = [f"### {sys.platform}", "", "| config | tree | wall s | rule s | wall - old (pairs) | rule - old (pairs) | server peak MB | with children MB | disk MB | symlinks |", "|---|---|---|---|---|---|---|---|---|---|"]
for config in ["default", "whole"]:
    for tree in pkg + tar:
        rows = {r["round"]: r for r in results if (r["tree"], r["config"], r["kind"]) == (tree, config, "time")}
        if not rows: continue
        base = {r["round"]: r for r in results if (r["tree"], r["config"], r["kind"]) == ("old-tar" if "tar" in tree else "old", config, "time")}
        m = lambda k: median(r[k] for r in rows.values())
        d = lambda k: median(rows[i][k] - base[i][k] for i in rows)
        k = rows[0]["disk"]
        lines.append(f"| {config} | {tree} | {m('wall'):.2f} | {m('rule'):.2f} | {d('wall'):+.2f} | {d('rule'):+.2f} | {m('server_mb'):.0f} | {m('tree_mb'):.0f} | {k['mb']:.0f} | {k['symlinks']} |")
lines += ["", "| config | tree | step | median ms |", "|---|---|---|---|"]
for config in ["default", "whole"]:
    for tree in pkg[:3]:
        rows = [r for r in results if (r["tree"], r["config"], r["kind"]) == (tree, config, "steps")]
        for step in rows[0]["steps"] if rows else []:
            lines.append(f"| {config} | {tree} | {step} | {median(r['steps'][step] for r in rows):.0f} |")
text = "\n".join(lines); print(text)
open(f"{LOGS}/summary.md", "w").write(text)
if "GITHUB_STEP_SUMMARY" in os.environ: open(os.environ["GITHUB_STEP_SUMMARY"], "a").write(text)
