# npm_translate_lock hubs share package repositories, on top of the stacked PR: overrides, a package that
# only the second hub uses directly, and the covering tests. Every check prints a RESULT line.
set -euo pipefail
patches=$(cd "$(dirname "$0")" && pwd)
base=$PWD
startup=
versions="7.7.1 8.9.0 9.4.0"
if [ "$RUNNER_OS" = Windows ]; then
  patches=$(cygpath -m "$patches")
  base=$(cygpath -m "$base")
  startup=--output_user_root=C:/b
  # The version of upstream's Windows job.
  versions=7.7.1
fi
export DO_NOT_TRACK=1
log=$base/../bazel.log
wrong=0
# A lockfile of e2e/pnpm_lockfiles names public repositories by their ssh URL, and there is no key here.
for url in ssh://git@github.com/ ssh://git@github.com: git@github.com:; do
  git config --global --add url.https://github.com/.insteadOf "$url"
done

# tree <name> <patch>...: a checkout of the base plus patches.
tree() {
  local name=$1 patch
  shift
  git -C "$base" worktree add -q --detach "../$name" HEAD
  for patch in "$@"; do git -C "$base/../$name" apply "$patches/rules-js-share-repos-$patch.patch"; done
}
tree old test
tree new test fix
tree no-guard test fix no-guard
tree first-hub-only test fix first-hub-only

b() {
  local command=$1
  shift
  bazel $startup "$command" --noannounce_rc --color=no --curses=no --lockfile_mode=off "$@"
}
bazel_test() {
  b test --nocache_test_results --test_output=errors --test_summary=short --keep_going \
    "--test_tag_filters=-skip-on-bazel$major" "--build_tag_filters=-skip-on-bazel$major" "$@"
}
bad() {
  echo "RESULT $version WRONG: $1"
  wrong=1
}

# passes <what> <least number of tests> <target>...
passes() {
  local what=$1 least=$2 code=0 ran
  shift 2
  echo "--- $what: $*"
  bazel_test "$@" > "$log" 2>&1 || code=$?
  ran=$(sed -n 's/^Executed \([0-9]*\) out of .*/\1/p' "$log" | tail -n 1)
  if [ "$code" != 0 ]; then
    tail -n 150 "$log"
    bad "$what: exit code $code"
  elif [ "${ran:-0}" -lt "$least" ]; then
    tail -n 50 "$log"
    bad "$what: ${ran:-0} tests ran, expected at least $least"
  else
    echo "RESULT $version ok: $what: $ran tests passed"
  fi
}

# fails <what> <exit code> <pattern> <target>: 1 is a failed build, 3 a failed test. A wrong flag is 2.
fails() {
  local what=$1 expected=$2 pattern=$3 code=0
  shift 3
  echo "--- $what: $*"
  bazel_test "$@" > "$log" 2>&1 || code=$?
  if [ "$code" = "$expected" ] && grep -E -m 1 -e "$pattern" "$log"; then
    echo "RESULT $version ok: $what: fails as expected"
  else
    tail -n 150 "$log"
    bad "$what: exit code $code, expected $expected with '$pattern'"
  fi
}

external() { echo "$(b info output_base 2> /dev/null | tr -d '\r')/external"; }

# workspace <tree> <directory> <hubs>: apps that run mkdirp through the hubs' package_json.bzl.
workspace() {
  local app dir=$base/../$1/e2e/$2
  mkdir "$dir"
  cd "$base/../$1/e2e/npm_translate_lock_multi"
  cp .bazelrc .bazelignore .bazelversion .npmrc "$dir"
  cat > "$dir/MODULE.bazel" <<'END'
bazel_dep(name = "rules_js", version = "0.0.0")
local_path_override(
    module_name = "rules_js",
    path = "../..",
)

npm = use_extension("@rules_js//npm:extensions.bzl", "npm")
END
  touch "$dir/BUILD.bazel"
  for app in $3; do
    mkdir "$dir/$app"
    cp "$app/package.json" "$app/pnpm-lock.yaml" "$app/pnpm-workspace.yaml" "$dir/$app"
    cat >> "$dir/MODULE.bazel" <<END
npm.npm_translate_lock(
    name = "${app}_npm",
    npmrc = "//:.npmrc",
    pnpm_lock = "//$app:pnpm-lock.yaml",
    verify_node_modules_ignored = "//:.bazelignore",
)
use_repo(npm, "${app}_npm")
END
    cat > "$dir/$app/BUILD.bazel" <<END
load("@${app}_npm//:defs.bzl", "npm_link_all_packages")
load("@${app}_npm//$app:mkdirp/package_json.bzl", mkdirp = "bin")

npm_link_all_packages()

mkdirp.mkdirp_test(
    name = "mkdirp_runs",
    args = ["--version"],
)
END
  done
  cd "$dir"
}

# override <app>: use a copy of the package repository that the base generated for the app's hub.
override() {
  mkdir -p copies
  cp -R "$base/../copies-$version/$1" copies/mkdirp
  cat >> MODULE.bazel <<END
local_repository = use_repo_rule("@bazel_tools//tools/build_defs/repo:local.bzl", "local_repository")
local_repository(
    name = "mkdirp_copy",
    path = "copies/mkdirp",
)
override_repo(npm, **{"${1}_npm__mkdirp__1.0.4": "mkdirp_copy"})
END
}

leave() {
  b clean --expunge > /dev/null 2>&1
  cd "$base"
}

# linked_from <what> <pattern>: which repository app2 links mkdirp from.
linked_from() {
  local packages
  if packages=$(b query 'deps(//app2:node_modules/mkdirp)' 2> "$log" | tr -d '\r' | grep '//:pkg$') \
    && echo "$packages" | grep -q -e "$2" && [ "$(echo "$packages" | wc -l)" -eq 1 ]; then
    echo "RESULT $version ok: $1: $packages"
  else
    tail -n 50 "$log"
    bad "$1: linked from '${packages:-}', expected $2"
  fi
}

no_factory="does not contain symbol 'bin_factory'"
for version in $versions; do
  export USE_BAZEL_VERSION=$version
  major=${version%%.*}
  actual=$(b version 2> /dev/null | tr -d '\r' | sed -n 's/^Build label: //p')
  [ "$actual" = "$version" ] || { echo "ERROR: Bazel is '$actual', not $version"; exit 1; }

  # Copies of the generated repositories, which export only `bin`.
  workspace old "copy-$major" "app1 app2"
  passes "old, two hubs, no override" 2 //app1:mkdirp_runs //app2:mkdirp_runs
  external=$(external)
  mkdir "$base/../copies-$version"
  for app in app1 app2; do
    found=$(find "$external/" -maxdepth 1 -name "*[~+]${app}_npm__mkdirp__1.0.4")
    [ -n "$found" ] || { echo "ERROR: no package repository of $app in $external"; ls "$external"; exit 1; }
    cp -RL "$found" "$base/../copies-$version/$app"
    touch "$base/../copies-$version/$app/REPO.bazel"
    grep -q '^bin = struct' "$base/../copies-$version/$app/package_json.bzl"
    if grep -q bin_factory "$base/../copies-$version/$app/package_json.bzl"; then echo "ERROR: not an old copy"; exit 1; fi
  done
  leave

  for tree in old no-guard new; do
    workspace $tree "one-$major" app2
    override app2
    if [ $tree = no-guard ]; then
      fails "$tree, one hub, override" 1 "$no_factory" //app2:mkdirp_runs
    else
      passes "$tree, one hub, override" 1 //app2:mkdirp_runs
      linked_from "$tree, one hub, override" mkdirp_copy
    fi
    leave
  done

  # What still changes: an override of the first hub's repository, and one of the second hub's.
  for tree in old new; do
    workspace $tree "first-$major" "app1 app2"
    override app1
    passes "$tree, first hub overridden, first hub" 1 //app1:mkdirp_runs
    if [ $tree = old ]; then
      passes "$tree, first hub overridden, second hub" 1 //app2:mkdirp_runs
      linked_from "$tree, first hub overridden, second hub" app2_npm__mkdirp__1.0.4
    else
      fails "$tree, first hub overridden, second hub" 1 "$no_factory" //app2:mkdirp_runs
    fi
    leave
    workspace $tree "second-$major" "app1 app2"
    override app2
    passes "$tree, second hub overridden" 2 //app1:mkdirp_runs //app2:mkdirp_runs
    if [ $tree = old ]; then
      linked_from "$tree, second hub overridden" mkdirp_copy
    else
      linked_from "$tree, second hub overridden" app1_npm__mkdirp__1.0.4
    fi
    leave
  done

  # A package that is transitive in the first hub and direct in the second.
  cd "$base/../first-hub-only/e2e/npm_translate_lock_multi"
  fails "package_json.bzl only for the first hub's direct packages" 1 \
    'app1_npm__semver__7\.7\.3.*package_json\.bzl' //app2:test
  leave
  for tree in old new; do
    cd "$base/../$tree/e2e/npm_translate_lock_multi"
    if [ "$RUNNER_OS" = Windows ]; then
      # The diff_tests compare a file with CRLF line ends there.
      passes "$tree, e2e/npm_translate_lock_multi" 2 //app1:test //app2:test
    else
      passes "$tree, e2e/npm_translate_lock_multi" 4 //...
    fi
    copies=$(find "$(external)/" -maxdepth 1 -name '*[~+]app[12]_npm__mkdirp__1.0.4' | wc -l | tr -d ' ')
    [ $tree = old ] && expected=2 || expected=1
    if [ "$copies" = $expected ]; then
      echo "RESULT $version ok: $tree: $copies extracted copies of mkdirp"
    else
      bad "$tree: $copies extracted copies of mkdirp, expected $expected"
    fi
    leave
  done

  cd "$base/../new/e2e/bzlmod"
  passes "new, e2e/bzlmod" 3 //...
  leave

  if [ "$RUNNER_OS" != Windows ]; then
    cd "$base/../old"
    fails "old, shared_package_repo_test" 3 "does not link the package from" //npm/private/test:shared_package_repo_test
    leave
    cd "$base/../new"
    if [ "$RUNNER_OS" = Linux ]; then
      passes "new, npm/private/test" 50 //npm/private/test/...
    else
      passes "new, shared_package_repo_test" 1 //npm/private/test:shared_package_repo_test
    fi
    leave
  fi
  if [ "$RUNNER_OS" = Linux ]; then
    cd "$base/../new/e2e/pnpm_lockfiles"
    passes "new, e2e/pnpm_lockfiles" 20 //...
    leave
  fi
done

[ $wrong = 0 ] || { echo "RESULT: not as predicted"; exit 1; }
echo "RESULT: as predicted"
