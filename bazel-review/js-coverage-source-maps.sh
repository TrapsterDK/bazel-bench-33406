# Coverage of compiled files in rules_js, with real ts_project targets.
# js-source-maps/*.patch apply to the base: the tests only, the change, and the change with
# coverage-real-paths stacked on it. coverage-real-paths-stacked.test has only the tests of the
# stacked commit and applies on top of the change.
set -euo pipefail
patches=$(cd "$(dirname "$0")/js-source-maps" && pwd)
root=$PWD
log=$(mktemp)
failed=0
startup=()
flags=(--noannounce_rc --lockfile_mode=off --nocache_test_results --test_output=errors)
if [[ $RUNNER_OS == Windows ]]; then
  startup=(--output_base=D:/b --windows_enable_symlinks)
  patches=$(cygpath -m "$patches")
  # Bazel cannot start a test with coverage on Windows before 8.5.0 (bazelbuild/bazel#26927).
  export USE_BAZEL_VERSION=8.9.0
  flags+=(--enable_runfiles)
fi
# For Bazel's telemetry-collecting dependencies of rules_ts, and for e2e/coverage/test.sh.
export DO_NOT_TRACK=1
bazel() {
  local command=$1
  shift
  command bazel "$command" --noannounce_rc "$@"
}
export -f bazel

coverage() { command bazel ${startup[@]+"${startup[@]}"} coverage "${flags[@]}" "$@"; }

use() {
  cd "$root"
  git reset -q --hard
  git clean -qfd
  # The directory stays, since git ignores its bazel-* links. An old report must not be read as a new one.
  rm -f e2e/ts_coverage/bazel-testlogs/*/coverage.dat
  for patch in "$@"; do git apply "$patches/$patch.patch"; done
  echo "=== ${*:-base}"
}

# A wrong result does not stop the script, so that one run shows all of them. It ends red.
wrong() {
  echo "WRONG: $*"
  failed=1
}

must_pass() {
  echo "--- must pass: $*"
  "$@" >"$log" 2>&1 || { tail -n 150 "$log"; wrong "failed: $*"; return 0; }
  tail -n 6 "$log"
  echo "RESULT passed as expected: $*"
}

must_fail() {
  local pattern=$1
  shift
  echo "--- must fail with '$pattern': $*"
  if "$@" >"$log" 2>&1; then tail -n 60 "$log"; wrong "passed: $*"; return 0; fi
  grep -E -m 5 -e "$pattern" "$log" || { tail -n 150 "$log"; wrong "other failure: $*"; return 0; }
  echo "RESULT failed as expected: $*"
}

ts_workspace() {
  mkdir -p "$root/e2e/ts_coverage"
  cd "$root/e2e/ts_coverage"
  cp ../coverage/.bazelversion .
  cat >.bazelrc <<'EOF'
import %workspace%/../../tools/preset.bazelrc
import %workspace%/../e2e.bazelrc
EOF
  cat >MODULE.bazel <<'EOF'
bazel_dep(name = "rules_js", version = "0.0.0")
local_path_override(
    module_name = "rules_js",
    path = "../..",
)

bazel_dep(name = "aspect_rules_ts", version = "3.10.1")

typescript = use_extension("@aspect_rules_ts//ts:extensions.bzl", "typescript")
typescript.deps(version = "5.6.2")
use_repo(typescript, "npm_typescript")
EOF
  cat >tsconfig.json <<'EOF'
{
    "compilerOptions": {
        "target": "es2022",
        "module": "commonjs",
        "sourceMap": true,
        "strict": true,
        "skipLibCheck": true,
        "types": []
    }
}
EOF
  cat >lib.ts <<'EOF'
type Name = string

export function covered(name: Name): number {
    return Math.max(
        name.length > 9 ? 1 : 2,
        3
    )
}

export function uncovered(): number {
    return 1
}
EOF
  cat >main.ts <<'EOF'
import { covered } from './lib'
import './plain'

if (covered('x') !== 3) throw new Error('wrong')
EOF
  # A file that is in every report, so that a missing report is not taken for a missing source.
  cat >plain.js <<'EOF'
exports.plain = 1
EOF
  cat >BUILD.bazel <<'EOF'
load("@aspect_rules_ts//ts:defs.bzl", "ts_project")
load("@rules_js//js:defs.bzl", "js_library", "js_test")

js_library(
    name = "plain",
    srcs = ["plain.js"],
)

ts_project(
    name = "lib",
    srcs = ["lib.ts", "main.ts"],
    source_map = True,
    transpiler = "tsc",
    tsconfig = "tsconfig.json",
)

js_test(
    name = "test",
    data = [
        ":lib",
        ":plain",
    ],
    entry_point = "main.js",
)

js_test(
    name = "no_patches_test",
    data = [
        ":lib",
        ":plain",
    ],
    entry_point = "main.js",
    patch_node_fs = False,
)
EOF
}

# ts_report <test> <line>...: the lines that the report of the test must have. Stops at the first
# missing one, so "MISSING <line>" also says that the lines before it are there.
ts_report() {
  local dat=bazel-testlogs/$1/coverage.dat line report
  shift
  [[ -s $dat ]] || { echo "NO REPORT in $dat"; return 1; }
  report=$(tr -d '\r' <"$dat")
  echo "$report"
  for line in "$@"; do
    grep -qxF "$line" <<<"$report" || { echo "MISSING $line"; return 1; }
  done
}

ts_flags=(--@aspect_rules_ts//ts:skipLibCheck=honor_tsconfig --repo_env=DO_NOT_TRACK=1)
lib=("SF:plain.js" "SF:lib.ts" "FNDA:1,covered" "FNDA:0,uncovered" "DA:5,1" "DA:11,0")
tests=(//js/private/test/coverage/... //js/private/coverage:all)

# The repo's pre-commit hooks for the changed files, also `bazel run //:format`. buildifier changes the
# generated npm snapshots on the base too, and .aspect/config.axl leaves them out.
pre_commit() {
  local files
  git add -A
  files=$(git diff --cached --name-only --diff-filter=d | grep -v '^npm/private/test/snapshots/')
  [[ -n $files ]] || { echo "no changed files"; return 1; }
  # shellcheck disable=SC2086
  pipx run --spec pre-commit==4.3.0 pre-commit run --show-diff-on-failure --files $files || return 1
  git diff --exit-code
}

# Run 52980047922 has the results of this part for Linux, and those of the package tests for Windows.
if [[ $RUNNER_OS == macOS ]]; then
  use coverage-source-maps.test
  must_fail "expected 'FN:3,sourceMapCovered'" coverage //js/private/test/coverage:source_map
  for test in sources_content extra_lines brackets no_line_lengths bad_map; do
    must_fail "expected 'SF:js/private/test/coverage/source_map.ts'" coverage "//js/private/test/coverage:$test"
  done
  for test in uncalled multi_line downleveled shared_line byte_order_mark; do
    must_fail "expected 'SF:js/private/test/coverage/$test.ts'" coverage "//js/private/test/coverage:$test"
  done
  use coverage-source-maps coverage-real-paths-stacked.test
  must_fail "expected 'FN:1,transpiledCovered'" coverage //js/private/test/coverage:real_path
  for test in real_path_compiled real_path_child; do
    must_fail "expected 'SF:js/private/test/coverage/source_map.ts'" coverage "//js/private/test/coverage:$test"
  done
fi

use
ts_workspace
must_pass coverage "${ts_flags[@]}" //:test
must_fail 'MISSING (SF:lib.ts|FNDA:1,covered)$' ts_report test "${lib[@]}"

use coverage-source-maps
if [[ $RUNNER_OS != Windows ]]; then
  # //js/private/coverage:all has the test that coverage.js is what the generator writes.
  must_pass coverage --keep_going "${tests[@]}"
  must_pass coverage --keep_going --experimental_split_coverage_postprocessing --experimental_fetch_all_coverage_outputs //js/private/test/coverage/...
  # The npm snapshots, which have the new dependency.
  snapshots=$(command bazel query --noannounce_rc --lockfile_mode=off 'filter("write_npm_translate_lock", kind(".*_test rule", //npm/private/test:all))')
  [[ -n $snapshots ]]
  # shellcheck disable=SC2086
  must_pass bazel test --lockfile_mode=off --keep_going $snapshots
fi
ts_workspace
must_pass coverage "${ts_flags[@]}" //:test //:no_patches_test
if [[ $RUNNER_OS != Windows ]]; then
  must_pass ts_report test "${lib[@]}"
else
  # The fs patches are always off, so only the entry point is found.
  must_fail 'MISSING (SF:lib.ts|FNDA:1,covered)$' ts_report test SF:main.ts "${lib[@]}"
fi
must_fail 'MISSING (SF:lib.ts|FNDA:1,covered)$' ts_report no_patches_test SF:main.ts "${lib[@]}"

use coverage-real-paths-stacked
if [[ $RUNNER_OS != Windows ]]; then
  must_pass coverage --keep_going "${tests[@]}"
fi
ts_workspace
must_pass coverage "${ts_flags[@]}" //:test //:no_patches_test
must_pass ts_report test "${lib[@]}"
must_pass ts_report no_patches_test "${lib[@]}"

# Every scenario of e2e/coverage, with the change alone and with both.
for change in coverage-source-maps coverage-real-paths-stacked; do
  use "$change"
  cd e2e/coverage
  if [[ $RUNNER_OS == Windows ]]; then
    # Before 1.43.0 bazel_features says that only Bazel 9 can make directory links, so with Bazel 8
    # rules_js makes file links to packages that are created later.
    printf '\nbazel_dep(name = "bazel_features", version = "1.43.0")\n' >>MODULE.bazel
    must_pass coverage //:test //:first_party_jslib_test
    if [[ $change == coverage-real-paths-stacked ]]; then
      must_pass ts_report test "FNDA:1,covered" "FNDA:0,uncovered"
    fi
  else
    must_pass ./test.sh
  fi
done
if [[ $RUNNER_OS == Linux ]]; then
  for change in coverage-source-maps coverage-real-paths-stacked; do
    use "$change"
    must_pass pre_commit
  done
fi
[[ $failed == 0 ]] || { echo "RESULT WRONG, see above"; exit 1; }
echo "RESULT ALL OK"
