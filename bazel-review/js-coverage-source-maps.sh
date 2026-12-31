# Coverage of compiled files in rules_js, with real ts_project targets.
# js-source-maps/*.patch apply to the base: the tests only, the change, and the change with
# coverage-real-paths stacked on it. coverage-real-paths-stacked.test has only the tests of the
# stacked commit and applies on top of the change.
set -euo pipefail
patches=$(cd "$(dirname "$0")/js-source-maps" && pwd)
root=$PWD
log=$(mktemp)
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
  for patch in "$@"; do git apply "$patches/$patch.patch"; done
  echo "=== ${*:-base}"
}

must_pass() {
  echo "--- must pass: $*"
  "$@" >"$log" 2>&1 || { tail -n 150 "$log"; echo "WRONG: failed"; exit 1; }
  tail -n 6 "$log"
  echo "RESULT passed as expected: $*"
}

must_fail() {
  local pattern=$1
  shift
  echo "--- must fail with '$pattern': $*"
  if "$@" >"$log" 2>&1; then tail -n 60 "$log"; echo "WRONG: passed"; exit 1; fi
  grep -E -m 5 -e "$pattern" "$log" || { tail -n 150 "$log"; echo "WRONG: other failure"; exit 1; }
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
    enable_runfiles = True,
    entry_point = "main.js",
)

js_test(
    name = "no_patches_test",
    data = [
        ":lib",
        ":plain",
    ],
    enable_runfiles = True,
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

# Reports have `\` in their paths on Windows, and the tests look for `/`.
use_slashes() {
  local file=$root/js/private/test/coverage/test.bzl
  cat >"$log.slashes" <<'EOF'
tr '\\134' / <"$COVERAGE_OUTPUT_FILE" >"$COVERAGE_OUTPUT_FILE.slashes"
cat "$COVERAGE_OUTPUT_FILE.slashes" >"$COVERAGE_OUTPUT_FILE"
EOF
  sed -i "/^    assertions = /r $log.slashes" "$file"
  grep -qF 'COVERAGE_OUTPUT_FILE.slashes' "$file"
}

package=//js/private/test/coverage
# Without the fs patches only the entry point is mapped by the first change.
entry_points=("$package":{source_map,sources_content,extra_lines,bundle,uncalled,multi_line,downleveled,shared_line,checked_in})
imported=("$package":{brackets,no_line_lengths,bad_map,byte_order_mark,real_path_compiled,real_path_child})

if [[ $RUNNER_OS != Windows ]]; then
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

if [[ $RUNNER_OS == Windows ]]; then
  # Some tests of the package may fail here on the base, so those that pass have to keep passing.
  use
  coverage --keep_going "$package/..." >"$log" 2>&1 || true
  grep -E '^//.* (PASSED|FAILED|NO STATUS)' "$log" || true
  mapfile -t passing < <(tr -d '\r' <"$log" | sed -nE 's#^(//[^ ]+) .*PASSED.*#\1#p')
  [[ ${#passing[@]} -gt 0 ]] || { tail -n 150 "$log"; echo "WRONG: no test passes on the base"; exit 1; }
  echo "RESULT ${#passing[@]} tests pass on the base"

  use coverage-source-maps.test
  use_slashes
  must_fail "expected 'FN:3,sourceMapCovered'" coverage "$package:source_map"

  use coverage-source-maps
  must_pass coverage --keep_going "${passing[@]}"
  use_slashes
  must_pass coverage --keep_going "${entry_points[@]}"

  use coverage-real-paths-stacked
  must_pass coverage --keep_going "${passing[@]}"
  use_slashes
  must_pass coverage --keep_going "${entry_points[@]}" "${imported[@]}"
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
echo "RESULT ALL OK"
