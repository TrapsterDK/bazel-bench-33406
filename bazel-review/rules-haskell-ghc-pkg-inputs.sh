# Runs the actions that call ghc-pkg with nothing but their listed inputs, as remote execution does,
# and measures what the longer list costs.
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-ghc-pkg-inputs
new_test=//tests/library-with-cbits:ghc-pkg-inputs-test
must_fail "new test without the fix" 'settings' test $flags --test_output=errors $new_test

cat > "$temp/only-inputs.py" <<'PY'
"""Runs the actions of an aquery in directories that only have their inputs."""
import json
import os
import re
import shutil
import subprocess
import sys

aquery, output_base, execroot, work = sys.argv[1:]
with open(aquery, encoding="utf-8") as file:
    graph = json.load(file)
fragments = {f["id"]: f for f in graph["pathFragments"]}
artifacts = {a["id"]: a["pathFragmentId"] for a in graph["artifacts"]}
depsets = {d["id"]: d for d in graph["depSetOfFiles"]}


def path(artifact):
    parts, fragment = [], artifacts[artifact]
    while fragment:
        parts.append(fragments[fragment]["label"])
        fragment = fragments[fragment].get("parentId")
    return "/".join(reversed(parts))


def inputs(ids):
    seen, todo, files = set(), list(ids), set()
    while todo:
        depset = todo.pop()
        if depset not in seen:
            seen.add(depset)
            files.update(depsets[depset].get("directArtifactIds", []))
            todo += depsets[depset].get("transitiveDepSetIds", [])
    return sorted(path(file) for file in files)


for number, action in enumerate(graph["actions"]):
    root = os.path.join(work, str(number))
    files = inputs(action["inputDepSetIds"])
    for file in files:
        source = os.path.join(output_base if file.startswith("external/") else execroot, file)
        target = os.path.join(root, file)
        if not os.path.exists(source):
            sys.exit(f"{action['mnemonic']}: the input {file} was not built")
        os.makedirs(os.path.dirname(target), exist_ok=True)
        try:
            os.link(os.path.realpath(source), target)
        except OSError:
            shutil.copy(source, target)
    outputs = [os.path.join(root, path(output)) for output in action["outputIds"]]
    for output in outputs:
        os.makedirs(os.path.dirname(output), exist_ok=True)
    env = {v["key"]: v.get("value", "") for v in action.get("environmentVariables", [])}
    if os.name == "nt":  # Bazel adds these itself.
        env = {k: os.environ[k] for k in ("SYSTEMROOT", "SYSTEMDRIVE", "TEMP", "TMP") if k in os.environ} | env
    program, *arguments = action["arguments"]
    if not os.path.isabs(program):  # Windows would look for it in the current directory.
        program = os.path.normpath(os.path.join(root, program))
    run = subprocess.run([program, *arguments], cwd=root, env=env, capture_output=True, text=True)
    written = all(os.path.exists(o) and os.path.getsize(o) for o in outputs)
    if written and action["mnemonic"] == "HaskellPackageDatabaseDump":
        # The installed GHC has all files. The dump has absolute paths, and their length changes the line breaks.
        ghc_pkg, = [file for file in files if os.path.basename(file).startswith("ghc-pkg")]
        installed = subprocess.run([os.path.join(output_base, ghc_pkg), "dump", "--global"], env=env, capture_output=True, check=True)
        with open(outputs[0], "rb") as file:
            dumps = file.read(), installed.stdout
        if os.name == "nt" and b"${pkgroot}/../../" in dumps[0]:
            sys.exit("the dump has the paths from before the edit in ghc_bindist.bzl")
        words = [re.sub(r"[^\s\"]*external[/\\]+", "", dump.decode(errors="replace")).split() for dump in dumps]
        if words[0] != words[1]:
            different = [pair for pair in zip(*words) if pair[0] != pair[1]][:3]
            sys.exit(f"the dump is not the one of the installed GHC: {len(words[0])} and {len(words[1])} words, {different}")
        print(f"the dump has the same {len(words[0])} words as the one of the installed GHC", file=sys.stderr)
    print(f"{action['mnemonic']}: {len(files)} inputs, exit {run.returncode}, output {'written' if written else 'missing'}")
    print(run.stderr[:600], file=sys.stderr)
PY
# In 9.10 bin/ghc-pkg of the bindist is the program. In 9.6 on Linux and macOS it is a script with the
# absolute path of the installed GHC, so it can't run anywhere else, whatever the inputs are. The CI uses
# 9.10 without bzlmod. On Windows ghc-pkg.exe of 9.6 is the program, and the CI uses bzlmod there.
if [ "$config" = windows-bindist ]; then
  only_flags=$flags
  prefix='.*~'
  python=python
else
  only_flags="$flags --noenable_bzlmod"
  prefix=
  export GHC_VERSION=9.10.3
  python=python3
fi
target=//tests/library-with-cbits:library-with-cbits
# A library target alone does not build its package databases, only a target that depends on it does.
cat > tests/package_databases.bzl <<'BZL'
load("@rules_haskell//haskell:providers.bzl", "HaskellInfo")

def _package_databases_impl(target, _ctx):
    info = target[HaskellInfo]
    return [OutputGroupInfo(package_databases = depset(transitive = [
        info.package_databases,
        info.empty_lib_package_databases,
    ]))]

package_databases = aspect(implementation = _package_databases_impl)
BZL
only_inputs() {
  local base root ghc
  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' bazel $startup build $only_flags --aspects=//tests:package_databases.bzl%package_databases --output_groups=+package_databases $target > "$temp/log" 2>&1 || { echo "bazel build: exit $?" >&2; tail -40 "$temp/log" | cut -c1-600 >&2; echo "build failed"; return; }
  base=$(bazel $startup info $only_flags output_base 2> /dev/null | tr -d '\r')
  root=$(bazel $startup info $only_flags execution_root 2> /dev/null | tr -d '\r')
  ghc=$(ls "$base/external" | grep -E "^${prefix}rules_haskell_ghc_(linux|darwin|windows)_(amd64|arm64)\$" | head -1)
  echo "GHC repository: $ghc" >&2
  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' bazel $startup aquery $only_flags --output=jsonproto "mnemonic(\"HaskellPackageDatabaseDump|HaskellRegisterPackage\", @@$ghc//:toolchain-impl + $target)" > "$temp/aquery.json" 2> "$temp/log" || { tail -40 "$temp/log" | cut -c1-600 >&2; echo "aquery failed"; return; }
  rm -rf "$temp/work"
  $python "$temp/only-inputs.py" "$temp/aquery.json" "$base" "$root" "$temp/work" > "$temp/only" || { cat "$temp/only" >&2; echo "script failed"; return; }
  tr -d '\r' < "$temp/only" | sed "s/^/INPUTS $1: /" >&2
  tr -d '\r' < "$temp/only" | sed -E 's/: [0-9]+ inputs//; s/exit -?[1-9][0-9]*/failed/' | sort -u | tr '\n' ';'
}
result "only listed inputs, without the fix" "$(only_inputs "without the fix")" "HaskellPackageDatabaseDump, failed, output missing;HaskellRegisterPackage, failed, output missing;"
with_fix
result "only listed inputs, with the fix" "$(only_inputs "with the fix")" "HaskellPackageDatabaseDump, exit 0, output written;HaskellRegisterPackage, exit 0, output written;"
rm -rf "$temp/work" tests/package_databases.bzl
unset GHC_VERSION

must_pass "new test with the fix" test $flags --test_output=errors $new_test
all_tests //tests/library-with-cbits/... //tests/binary-with-lib/... //tests/library-deps/... //tests/binary-simple/... //tests/haskell_cabal_package/... //tests/package-reexport/...
[ "$status" = 0 ] || finish

# 200 small libraries, one HaskellRegisterPackage action each.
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
if len(times) != 200:
    sys.exit(f"RESULT cost {sys.argv[1]}: {len(times)} register actions in the profile, expected 200")
print(f"RESULT cost {sys.argv[1]}: median {statistics.median(times):.0f} ms, sum {sum(times) / 1000:.1f} s, whole build {sys.argv[3]} s")
PY
cost() {
  bazel $startup clean > /dev/null 2>&1
  local start=$SECONDS
  must_pass "200 libraries, $1" build $flags --noslim_profile --profile="$temp/profile.gz" //tests/register_cost:all
  $python "$temp/cost.py" "$1" "$temp/profile.gz" $((SECONDS - start)) || status=1
}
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
