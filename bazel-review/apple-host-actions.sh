# apple_support: does building the crosstool files once for all platforms save time?
# 1. The analysis tests fail without the change and pass with it.
# 2. Four variants (base, change, each also with the faster module map script of apple_support#725)
#    build for three platforms, five rounds, with path mapping and an empty disk cache each time.
# 3. All tests, on the base and with the change: no test may fail only with the change.
set -eu
bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
log="$RUNNER_TEMP/log"
out="$RUNNER_TEMP/out"
mkdir -p "$out"
status=0

b() { local command="$1"; shift; bazel --nohome_rc "$command" $flags "$@"; }

# use [PATCH...]: the base plus these patches.
use() {
  git reset -q --hard
  git clean -qfd
  local patch
  for patch in "$@"; do git apply "$bench/apple-host-actions-$patch.patch"; done
}

xcodebuild -version
sysctl -n hw.ncpu

suite=//test:apple_genrule_platform_tests
use test
rc=0
b test "$suite" > "$log" 2>&1 || rc=$?
tail -40 "$log" | cut -c1-600
# 3: the build worked and a test failed.
if [ "$rc" = 3 ] && grep -qE '(wrapped_clang|modulemap)_linux_first_test .*FAILED' "$log"; then
  echo "RESULT analysis tests without the change: fail as expected"
else
  echo "RESULT analysis tests without the change: exit $rc, not the expected failure"; status=1
fi
use test fix
rc=0
b test "$suite" > "$log" 2>&1 || rc=$?
tail -20 "$log" | cut -c1-600
passed=$(grep -cE '^//test:.* PASSED' "$log" || true)
echo "RESULT analysis tests with the change: exit $rc, $passed passed"
[ "$rc" = 0 ] && [ "$passed" -gt 0 ] || status=1

targets="//test/test_data:ios_binary //test/test_data:watch_binary //test/test_data:macos_binary"
build() {
  local variant="$1" rc=0 cache="$RUNNER_TEMP/disk-cache"
  shift
  use "$@"
  b clean > /dev/null 2>&1
  rm -rf "$cache"
  b build --experimental_output_paths=strip --disk_cache="$cache" \
    --execution_log_json_file="$RUNNER_TEMP/exec.json" $targets > "$log" 2>&1 || rc=$?
  if [ "$rc" != 0 ]; then
    tail -60 "$log"
    echo "RESULT $round $variant: exit $rc"; status=1
    return
  fi
  local elapsed path maps count
  elapsed=$(sed -nE 's/.*Elapsed time: ([0-9.]+)s.*/\1/p' "$log" | tail -1)
  path=$(sed -nE 's/.*Critical Path: ([0-9.]+)s.*/\1/p' "$log" | tail -1)
  maps='select(any(.listedOutputs[]?; endswith("layering_check.modulemap")) and .runner != "deduplicated" and (.cacheHit | not))'
  count=$(jq -r "$maps | .runner" "$RUNNER_TEMP/exec.json" | wc -l | tr -d ' ')
  maps=$(jq -r "$maps | .metrics.executionWallTime // \"0s\"" "$RUNNER_TEMP/exec.json" | tr '\n' ' ')
  echo "RESULT $round $variant: elapsed $elapsed s, critical path $path s, module map ran $count times: $maps"
  # The first round only warms up the file system.
  [ "$round" = 0 ] || echo "$elapsed $path" >> "$out/$variant"
}
one() {
  case "$1" in
    base) build base ;;
    change) build change fix ;;
    base-725) build base-725 725 ;;
    change-725) build change-725 fix 725 ;;
  esac
}
# The order turns round every time, so a drift of the machine hits all variants.
for round in 0 1 2 3 4 5; do
  order="base change base-725 change-725"
  [ $((round % 2)) = 0 ] || order="change-725 base-725 change base"
  for variant in $order; do one "$variant"; done
done
median() { cut -d' ' -f"$2" "$out/$1" | sort -n | awk '{ v[NR] = $1 } END { print v[int((NR + 1) / 2)] }'; }
for variant in base change base-725 change-725; do
  if [ "$(wc -l < "$out/$variant" 2> /dev/null || echo 0)" -eq 5 ]; then
    echo "RESULT median $variant: elapsed $(median "$variant" 1) s, critical path $(median "$variant" 2) s"
  else
    echo "RESULT median $variant: builds missing"; status=1
  fi
done

all_tests() {
  local variant="$1" rc=0
  shift
  use "$@"
  b test --keep_going --test_tag_filters=-skipci //... > "$log" 2>&1 || rc=$?
  tail -30 "$log" | cut -c1-400
  grep -E '^//[^ ]+ .*(FAILED|TIMEOUT|NO STATUS)' "$log" | cut -d' ' -f1 | sort -u > "$out/$variant.failed" || true
  passed=$(grep -cE '^//.* PASSED' "$log" || true)
  echo "RESULT all tests, $variant: exit $rc, $passed passed, $(wc -l < "$out/$variant.failed" | tr -d ' ') failed"
  # 0: all passed. 3: the build worked and a test failed.
  { [ "$rc" = 0 ] || [ "$rc" = 3 ]; } && [ "$passed" -gt 0 ] || status=1
}
all_tests base
all_tests change test fix
new=$(comm -13 "$out/base.failed" "$out/change.failed")
if [ -n "$new" ]; then echo "RESULT fails only with the change: $new"; status=1; fi
use
bazel --nohome_rc shutdown
exit "$status"
