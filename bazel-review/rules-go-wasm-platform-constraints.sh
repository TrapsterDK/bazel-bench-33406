# Runs the starlark, cross and c_linkmodes tests on the base and with the patch and compares the
# names of the failing tests. Each side has its own output root, because go_bazel_test keeps its
# nested Bazel's outputs there and would otherwise start warm on the second side.
# On a runner with four cores the default timeout can end proto_test while it still compiles
# protoc, so it also runs with the patch and a longer timeout, and must pass there.
# The pure mode test for wasm must fail with only the pure mode line reverted.
set -eu
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
test=//tests/core/starlark/cgo:wasm_pure_test
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

run_tests() {
  rc=0
  bazel --output_user_root="$RUNNER_TEMP/$1" test $flags --keep_going --test_output=errors \
    //tests/core/starlark/... \
    //tests/core/cross/... \
    //tests/core/c_linkmodes/... > "$RUNNER_TEMP/$1.log" 2>&1 || rc=$?
  grep -E '^//|^Executed|^ERROR|^FAIL|^TIMEOUT|^panic:|^--- FAIL' "$RUNNER_TEMP/$1.log" | cut -c1-1000 || true
  sed -nE 's/^(\/\/[^ ]+) +(\(cached\) +)?(FAILED|TIMEOUT|NO STATUS|INCOMPLETE|REMOTE FAILURE|FLAKY).*/\1 \3/p' \
    "$RUNNER_TEMP/$1.log" | sort -u > "$RUNNER_TEMP/$1.failing"
  echo "RESULT failing tests, $1: exit $rc, $(paste -sd, "$RUNNER_TEMP/$1.failing")"
  # 0 is all passed and 3 is some tests failed. Anything else did not run every test.
  case $rc in 0|3) ;; *) status=1 ;; esac
}

run_tests base
bazel --output_user_root="$RUNNER_TEMP/base" clean --expunge

git apply "$(realpath ../bench/bazel-review/rules-go-wasm-platform-constraints.patch)"
bazel="bazel --output_user_root=$RUNNER_TEMP/patch"

cp go/private/context.bzl "$RUNNER_TEMP/context.bzl"
sed -i 's/ or toolchain\.default_goarch == "wasm",$/,/' go/private/context.bzl
if cmp -s go/private/context.bzl "$RUNNER_TEMP/context.bzl"; then
  echo "the line to revert was not found"
  exit 1
fi
rc=0
$bazel test $flags --test_output=all "$test" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
tail -40 "$RUNNER_TEMP/log" | cut -c1-1000
if [ "$rc" = 3 ] && grep -q 'must not use cgo' "$RUNNER_TEMP/log"; then
  result "wasm_pure_test without the line" "uses cgo" "uses cgo"
else
  result "wasm_pure_test without the line" "exit $rc, no cgo message" "uses cgo"
fi
cp "$RUNNER_TEMP/context.bzl" go/private/context.bzl

run_tests patch
new=$(comm -13 <(cut -d' ' -f1 "$RUNNER_TEMP/base.failing") <(cut -d' ' -f1 "$RUNNER_TEMP/patch.failing") | paste -sd,)
result "tests that fail only with the patch" "${new:-none}" "none"

rc=0
$bazel test $flags --test_output=errors --test_timeout=1800 //tests/core/cross:proto_test || rc=$?
result "proto_test with the patch and a longer timeout" "exit $rc" "exit 0"

for platform in js_wasm wasip1_wasm; do
  rc=0
  $bazel build $flags --platforms=//go/toolchain:$platform //tests/core/cross:wasm_bin || rc=$?
  result "build for $platform" "exit $rc" "exit 0"
done
$bazel shutdown
exit $status
