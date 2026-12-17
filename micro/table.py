# Create plus delete per file from micro.tsv files: table.py <dir with micro-*/micro.tsv>
import csv, glob, statistics as st, sys, collections
rows = []
for f in glob.glob(sys.argv[1] + "/*/micro.tsv"):
    rows += list(csv.DictReader(open(f), delimiter="\t"))
d = collections.defaultdict(dict)
for r in rows:
    k = (r["label"], int(r["size"]), int(r["count"]))
    d[k].setdefault(r["round"], {})[r["arm"]] = (int(r["create_ns"]) + int(r["delete_ns"])) / int(r["count"]) / 1000
def fmt(x):
    return f"{x:,.0f}" if abs(x) >= 100 else f"{x:.0f}"
def name(s):
    return {1024: "1 KB", 1048576: "1 MB", 104857600: "100 MB"}[s]
for label in sorted({k[0] for k in d}):
    print(f"\n{label}")
    print("| size | files | link | copy | symlink | copy - link (paired) | rounds |")
    print("|---|--:|--:|--:|--:|--:|--:|")
    for k in sorted(k for k in d if k[0] == label):
        rs = d[k]
        med = lambda a: st.median(v[a] for v in rs.values() if a in v)
        pd = st.median(v["copy"] - v["link"] for v in rs.values() if "copy" in v and "link" in v)
        print(f"| {name(k[1])} | {k[2]:,} | {fmt(med('link'))} | {fmt(med('copy'))} | {fmt(med('symlink'))} | +{fmt(pd)} | {len(rs)} |")
