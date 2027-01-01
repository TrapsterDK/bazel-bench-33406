# Measures what the longer list of inputs costs the actions that call ghc-pkg.
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-ghc-pkg-inputs
# The labels are not paths for MSYS to convert.
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'
if [ "$config" = windows-bindist ]; then python=python actions=400; else python=python3 actions=600; fi
with_fix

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

with gzip.open(sys.argv[2], "rt", encoding="utf-8") as file:
    events = json.load(file)["traceEvents"]
times = [e["dur"] / 1000 for e in events if e.get("cat") == "action processing" and "HaskellRegisterPackage" in e["name"]]
expected = int(sys.argv[4])
if len(times) != expected:
    sys.exit(f"RESULT cost {sys.argv[1]}: {len(times)} register actions in the profile, expected {expected}")
print(f"RESULT cost {sys.argv[1]}: {len(times)} register actions, median {statistics.median(times):.0f} ms, sum {sum(times) / 1000:.1f} s, whole build {sys.argv[3]} s")
PY
databases="--aspects=//tests:package_databases.bzl%package_databases --output_groups=+package_databases"
cost() {
  bazel $startup clean > /dev/null 2>&1
  local start=$SECONDS
  must_pass "200 libraries, $1" build $flags --noslim_profile --profile="$temp/profile.gz" $databases //tests/register_cost:all
  $python "$temp/cost.py" "$1" "$temp/profile.gz" $((SECONDS - start)) $actions || status=1
}
# Downloads and the analysis of the first build are not part of the cost.
must_pass "200 libraries, first build" build $flags $databases //tests/register_cost:all
# The order changes every round, so that a machine that gets slower or faster does not count for one side.
for round in 1 2 3 4; do
  if [ $((round % 2)) = 1 ]; then
    cost "with the fix, round $round"
    without_fix
    cost "without the fix, round $round"
  else
    cost "without the fix, round $round"
    with_fix
    cost "with the fix, round $round"
  fi
done
finish
