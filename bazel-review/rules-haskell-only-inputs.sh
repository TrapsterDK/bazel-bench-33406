# Sourced. `only_inputs <what>` runs the actions of $target that call ghc-pkg with nothing but their listed inputs.
# It needs $only_flags, $python, $package (a package for the aspect) and $prefix (the name of the GHC repository up to
# the part that is the same with and without bzlmod).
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
        ghc_pkg, = [file for file in files if os.path.basename(file).startswith("ghc-pkg") and "/lib/bin/" not in file]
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
# A library target alone does not build its package databases, only a target that depends on it does.
cat > $package/package_databases.bzl <<'BZL'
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
  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' bazel $startup build $only_flags --aspects=//$package:package_databases.bzl%package_databases --output_groups=+package_databases $target > "$temp/log" 2>&1 || { echo "bazel build: exit $?" >&2; tail -40 "$temp/log" | cut -c1-600 >&2; echo "build failed"; return; }
  base=$(bazel $startup info $only_flags output_base 2> /dev/null | tr -d '\r')
  root=$(bazel $startup info $only_flags execution_root 2> /dev/null | tr -d '\r')
  ghc=$(ls "$base/external" | grep -E "^${prefix}rules_haskell_ghc_(linux|darwin|windows)_(amd64|arm64)\$" | head -1)
  echo "GHC repository: $ghc" >&2
  [ -n "$ghc" ] || { tail -20 "$temp/log" | cut -c1-300 >&2; echo "output base: $base" >&2; ls "$base/external" | grep -v '\.marker$' | head -80 >&2; echo "no GHC repository"; return; }
  MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' bazel $startup aquery $only_flags --output=jsonproto "mnemonic(\"HaskellPackageDatabaseDump|HaskellRegisterPackage\", @@$ghc//:toolchain-impl + $target)" > "$temp/aquery.json" 2> "$temp/log" || { tail -40 "$temp/log" | cut -c1-600 >&2; echo "aquery failed"; return; }
  rm -rf "$temp/work"
  $python "$temp/only-inputs.py" "$temp/aquery.json" "$base" "$root" "$temp/work" > "$temp/only" || { cat "$temp/only" >&2; echo "script failed"; return; }
  tr -d '\r' < "$temp/only" | sed "s/^/INPUTS $1: /" >&2
  tr -d '\r' < "$temp/only" | sed -E 's/: [0-9]+ inputs//; s/exit -?[1-9][0-9]*/failed/' | sort -u | tr '\n' ';'
}
