# Runs the pure mode test for wasm with only the pure mode line reverted, which must fail,
# and then with the whole patch, together with the tests around it.
set -eu
git apply "$(realpath ../bench/bazel-review/rules-go-wasm-platform-constraints.patch)"
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
test=//tests/core/starlark/cgo:wasm_pure_test
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

cp go/private/context.bzl "$RUNNER_TEMP/context.bzl"
sed -i 's/ or toolchain\.default_goarch == "wasm",$/,/' go/private/context.bzl
if cmp -s go/private/context.bzl "$RUNNER_TEMP/context.bzl"; then
  echo "the line to revert was not found"
  exit 1
fi
rc=0
bazel test $flags --test_output=all "$test" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
tail -40 "$RUNNER_TEMP/log" | cut -c1-1000
if [ "$rc" = 3 ] && grep -q 'must not use cgo' "$RUNNER_TEMP/log"; then
  result "wasm_pure_test without the line" "uses cgo" "uses cgo"
else
  result "wasm_pure_test without the line" "exit $rc, no cgo message" "uses cgo"
fi

cp "$RUNNER_TEMP/context.bzl" go/private/context.bzl
rc=0
bazel test $flags --keep_going --test_output=errors \
  //tests/core/starlark/... \
  //tests/core/cross/... \
  //tests/core/c_linkmodes/... || rc=$?
result "starlark, cross and c_linkmodes tests" "exit $rc" "exit 0"
for platform in js_wasm wasip1_wasm; do
  rc=0
  bazel build $flags --platforms=//go/toolchain:$platform //tests/core/cross:wasm_bin || rc=$?
  result "build for $platform" "exit $rc" "exit 0"
done
bazel shutdown
exit $status
