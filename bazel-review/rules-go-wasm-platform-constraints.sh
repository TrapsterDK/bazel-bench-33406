# Runs each new test with only its part of the fix reverted, where it must fail for the expected
# reason, and with the whole patch, with Bazel 9 and the oldest supported Bazel. Then runs the tests
# around the change on the base and with the patch and compares the names of the failing tests.
# Each side has its own output root, because go_bazel_test keeps its nested Bazel's outputs there and
# would otherwise start warm on the second side. The timeout is raised on both sides, since a runner
# with four cores can need more than the default for proto_test, which compiles protoc.
set -eu
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
cgo=//tests/core/starlark/cgo
wasm_tests="//tests/core/cross:wasm_test $cgo:wasm_pure_test $cgo:wasm_explicit_pure_off_test"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

run_tests() {
  rc=0
  bazel --output_user_root="$RUNNER_TEMP/$1" test $flags --keep_going --test_output=errors \
    --test_timeout=1800 \
    //tests:buildifier_test \
    //tests/core/cgo/... \
    //tests/core/stdlib/... \
    //tests/core/starlark/... \
    //tests/core/cross/... \
    //tests/core/c_linkmodes/... > "$RUNNER_TEMP/$1.log" 2>&1 || rc=$?
  grep -E '^//|^Executed|^ERROR|^FAIL|^TIMEOUT|^panic:|^--- FAIL|reformat' "$RUNNER_TEMP/$1.log" | cut -c1-1000 || true
  sed -nE 's/^(\/\/[^ ]+) +(\(cached\) +)?(FAILED|TIMEOUT|NO STATUS|INCOMPLETE|REMOTE FAILURE|FLAKY).*/\1 \3/p' \
    "$RUNNER_TEMP/$1.log" | sort -u > "$RUNNER_TEMP/$1.failing"
  echo "RESULT failing tests, $1: exit $rc, $(paste -sd, "$RUNNER_TEMP/$1.failing")"
  # 0 is all passed and 3 is some tests failed. Anything else did not run every test.
  case $rc in 0|3) ;; *) status=1 ;; esac
}

# must_fail <name> <test> <text the log must contain>
must_fail() {
  rc=0
  $bazel test $flags --test_output=all "$2" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -40 "$RUNNER_TEMP/log" | cut -c1-1000
  if [ "$rc" != 0 ] && grep -qF -- "$3" "$RUNNER_TEMP/log"; then
    result "$1" "fails as expected" "fails as expected"
  else
    result "$1" "exit $rc" "fails as expected"
  fi
}

# revert <file> <sed expression>
revert() {
  sed -i -E "$2" "$1"
  if cmp -s "$1" "$RUNNER_TEMP/$(basename "$1")"; then
    echo "the lines to revert were not found in $1"
    exit 1
  fi
}

restore() {
  cp "$RUNNER_TEMP/context.bzl" "$RUNNER_TEMP/platforms.bzl" go/private/
}

run_tests base
bazel --output_user_root="$RUNNER_TEMP/base" clean --expunge

git apply "$(realpath ../bench/bazel-review/rules-go-wasm-platform-constraints.patch)"
cp go/private/context.bzl go/private/platforms.bzl "$RUNNER_TEMP/"
bazel="bazel --output_user_root=$RUNNER_TEMP/patch"

revert go/private/platforms.bzl '/"(wasip1|wasm)": "@platforms/d'
must_fail "wasm_test without the constraints" //tests/core/cross:wasm_test "o matching toolchains found"
restore
revert go/private/context.bzl 's/ or toolchain\.default_goarch == "wasm",$/,/'
must_fail "wasm_pure_test without the pure mode line" $cgo:wasm_pure_test "must not use cgo"
restore
revert go/private/context.bzl "/^ +if cgo_disabled:$/,/cgo is disabled for its platform/d"
must_fail "wasm_explicit_pure_off_test without the message" $cgo:wasm_explicit_pure_off_test \
  "no C++ toolchain could be found"
restore

for version in "$(cat .bazelversion)" 7.7.0; do
  rc=0
  USE_BAZEL_VERSION=$version $bazel test $flags --keep_going --test_output=errors $wasm_tests || rc=$?
  result "new tests with the patch, Bazel $version" "exit $rc" "exit 0"
done

run_tests patch
new=$(comm -13 <(cut -d' ' -f1 "$RUNNER_TEMP/base.failing") <(cut -d' ' -f1 "$RUNNER_TEMP/patch.failing") | paste -sd,)
result "tests that fail only with the patch" "${new:-none}" "none"

for platform in js_wasm wasip1_wasm; do
  rc=0
  $bazel build $flags --platforms=//go/toolchain:$platform //tests/core/cross:wasm_bin || rc=$?
  result "build for $platform" "exit $rc" "exit 0"
done
$bazel shutdown
exit $status
