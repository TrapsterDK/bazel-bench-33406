# Measures what the longer list of inputs costs the actions that call ghc-pkg.
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-ghc-pkg-inputs
# The labels are not paths for MSYS to convert.
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'
if [ "$config" = windows-bindist ]; then python=python actions=400; else python=python3 actions=600; fi
with_fix
# From here only toolchain.bzl changes. A change of ghc_bindist.bzl makes Bazel fetch GHC again, which took 80 s of
# each build after a switch. What the fix changes in that file only matters on Windows.
git -C .. diff -- haskell/toolchain.bzl > "$temp/fix.patch"
[ -s "$temp/fix.patch" ]

# 200 small libraries. On Linux and macOS each has a HaskellRegisterPackage action for the link of its shared
# library. On Windows there are no shared libraries, and a build of the library does not register its two package
# databases, so 0 of these actions ran there. The aspect asks for them.
cat > tests/package_databases.bzl <<'BZL'
load("@rules_haskell//haskell:providers.bzl", "HaskellInfo")

def _package_databases_impl(target, _ctx):
    if HaskellInfo not in target:
        return []
    info = target[HaskellInfo]
    return [OutputGroupInfo(package_databases = depset(transitive = [
        info.package_databases,
        info.empty_lib_package_databases,
    ]))]

package_databases = aspect(implementation = _package_databases_impl)
BZL
mkdir tests/register_cost
cat > tests/register_cost/BUILD.bazel <<'BUILD'
load("@rules_haskell//haskell:defs.bzl", "haskell_library")

package(default_testonly = 1)

[
    genrule(
        name = "src%d" % i,
        outs = ["M%d.hs" % i],
        cmd = "echo 'module M%d where' > $@" % i,
    )
    for i in range(200)
]

[
    haskell_library(
        name = "lib%d" % i,
        srcs = ["M%d.hs" % i],
        deps = ["//tests/hackage:base"],
    )
    for i in range(200)
]
BUILD
cat > "$temp/cost.py" <<'PY'
import gzip
import json
import statistics
import sys

_, side, pair, position, profile, seconds, expected, results = sys.argv
with gzip.open(profile, "rt", encoding="utf-8") as file:
    events = json.load(file)["traceEvents"]
times = [e["dur"] / 1000 for e in events if e.get("cat") == "action processing" and "HaskellRegisterPackage" in e["name"]]
if len(times) != int(expected):
    sys.exit(f"RESULT cost {side} the fix, pair {pair}: {len(times)} register actions in the profile, expected {expected}")
row = {"side": side, "pair": int(pair), "position": position, "median ms": statistics.median(times), "sum s": sum(times) / 1000, "build s": int(seconds)}
print(f"RESULT cost pair {pair}, {position}, {side} the fix: median {row['median ms']:.0f} ms, sum {row['sum s']:.1f} s, whole build {seconds} s")
with open(results, "a", encoding="utf-8") as file:
    file.write(json.dumps(row) + "\n")
PY
cat > "$temp/summary.py" <<'PY'
import json
import statistics
import sys

with open(sys.argv[1], encoding="utf-8") as file:
    rows = [json.loads(line) for line in file]
pairs = {}
for row in rows:
    # Pair 0 is the warm-up.
    if row["pair"]:
        pairs.setdefault(row["pair"], {})[row["side"]] = row
if len(pairs) != int(sys.argv[2]) or any(len(pair) != 2 for pair in pairs.values()):
    sys.exit("RESULT summary: pairs are missing")
for key in ["median ms", "sum s", "build s"]:
    changes = [100 * (pair["with"][key] / pair["without"][key] - 1) for pair in pairs.values()]
    slower = sum(change > 0 for change in changes)
    middle = {side: statistics.median(pair[side][key] for pair in pairs.values()) for side in ["without", "with"]}
    order = [statistics.median(change for change, pair in zip(changes, pairs.values()) if pair["with"]["position"] == position) for position in ["first", "second"]]
    print(f"RESULT summary {key}: without {middle['without']:.1f}, with {middle['with']:.1f}, slower with the fix in {slower} of {len(changes)} pairs, "
          f"median change {statistics.median(changes):+.1f}% (from {min(changes):+.1f}% to {max(changes):+.1f}%; with the fix first {order[0]:+.1f}%, second {order[1]:+.1f}%)")
PY
targets="--aspects=//tests:package_databases.bzl%package_databases --output_groups=+package_databases //tests/register_cost:all"
now=with
# cost <with or without> <pair> <first or second>
cost() {
  if [ "$1" != $now ]; then
    if [ "$1" = with ]; then with_fix; else without_fix; fi
    now=$1
  fi
  # Loading, fetching and analysis that a switch causes are not part of the build that is measured.
  local start=$SECONDS
  run_bazel build $flags --nobuild $targets
  [ "$rc" = 0 ] || { tail -40 "$temp/log" | cut -c1-500; result "analysis" "exit $rc" "exit 0"; finish; }
  echo "analysis: $((SECONDS - start)) s, repositories fetched: $(grep -ciE 'fetching (repository )?@' "$temp/log" || true)"
  bazel $startup clean > /dev/null 2>&1
  sleep 5
  start=$SECONDS
  run_bazel build $flags --noslim_profile --profile="$temp/profile.gz" $targets
  local seconds=$((SECONDS - start))
  [ "$rc" = 0 ] || { tail -40 "$temp/log" | cut -c1-500; result "200 libraries, $1 the fix" "exit $rc" "exit 0"; finish; }
  $python "$temp/cost.py" "$1" "$2" "$3" "$temp/profile.gz" "$seconds" "$actions" "$temp/results" || { status=1; finish; }
}
pairs=12
rm -f "$temp/results"
# Pair 0 is a warm-up. The side that goes first alternates.
for pair in $(seq 0 $pairs); do
  if [ $((pair % 2)) = 1 ]; then sides="with without"; else sides="without with"; fi
  position=first
  for side in $sides; do
    cost $side $pair $position
    position=second
  done
done
$python "$temp/summary.py" "$temp/results" $pairs || status=1
finish
