# apple_support: does making the layering check module map once for all platforms save time?
# 1. The module map test fails on the base and without path mapping, and passes with the change.
# 2. The module map has the same content as before, also with another Xcode in DEVELOPER_DIR.
# 3. Four variants (base, change, each also with the faster script of apple_support#725) build for
#    three platforms with path mapping and an empty disk cache each time: a warm-up and six rounds.
# 4. The path stripping targets of the CI, and all tests on the base and with the change: no test
#    may fail only with the change.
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

bazel --version
source "$bench/apple-host-actions-suite.sh"

# 2: the content of the module map.
map_target=//crosstool:generate_layering_check_modulemap
module_map() {
  local name="$1" rc=0
  shift
  b build "$@" "$map_target" > "$log" 2>&1 || rc=$?
  if [ "$rc" != 0 ]; then
    tail -40 "$log"
    echo "RESULT module map, $name: exit $rc"; status=1
    return
  fi
  cp -f bazel-bin/crosstool/layering_check.modulemap "$out/$name.modulemap"
}
selected="$(cd "$(xcode-select -p)" && pwd -P)"
other=""
for xcode in /Applications/Xcode*.app; do
  developer="$(cd "$xcode/Contents/Developer" && pwd -P)"
  [ "$developer" = "$selected" ] || other="$developer"
done
echo "selected Xcode $selected, other Xcode $other"
for variant in base change; do
  if [ "$variant" = base ]; then use; else use fix; fi
  module_map "$variant-default"
  module_map "$variant-other" "--action_env=DEVELOPER_DIR=$other"
done
for kind in default other; do
  if [ -s "$out/base-$kind.modulemap" ] && cmp "$out/base-$kind.modulemap" "$out/change-$kind.modulemap"; then
    echo "RESULT module map, $kind Xcode: same as before, $(wc -l < "$out/base-$kind.modulemap" | tr -d ' ') lines"
  else
    echo "RESULT module map, $kind Xcode: differs or missing"; status=1
  fi
done
if cmp -s "$out/base-default.modulemap" "$out/base-other.modulemap"; then
  echo "NOTE both Xcodes give the same module map, so this says nothing about DEVELOPER_DIR"
fi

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
  # Round 0 only warms up the file system; it is not in the medians.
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
for round in 0 1 2 3 4 5 6; do
  order="base change base-725 change-725"
  [ $((round % 2)) = 0 ] || order="change-725 base-725 change base"
  for variant in $order; do one "$variant"; done
done
median() { cut -d' ' -f"$2" "$out/$1" | sort -n | awk '{ v[NR] = $1 } END { printf "%.1f", (v[int((NR + 1) / 2)] + v[int(NR / 2) + 1]) / 2 }'; }
for variant in base change base-725 change-725; do
  if [ "$(wc -l < "$out/$variant" 2> /dev/null || echo 0)" -eq 6 ]; then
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
# The "Path stripping" jobs of the CI, with both toolchains.
for rules_based in 1 0; do
  use test fix
  rc=0
  b test --config=path-stripping --repo_env=APPLE_SUPPORT_RULES_BASED_TOOLCHAIN=$rules_based \
    //test/header_parsing:valid_header //test/layering_check:good_layering_check_objc \
    //test/test_data:cc_test_binary //test/layering_check:good_layering_check //test/rpaths:test \
    //test:cc_test_with_objc_deps //test:linkstamp_test > "$log" 2>&1 || rc=$?
  passed=$(grep -cE '^//.* PASSED' "$log" || true)
  echo "RESULT path stripping job, rules based toolchain $rules_based: exit $rc, $passed passed"
  if [ "$rc" != 0 ] || [ "$passed" = 0 ]; then tail -40 "$log"; status=1; fi
done
all_tests base
all_tests change test fix
new=$(comm -13 "$out/base.failed" "$out/change.failed")
if [ -n "$new" ]; then echo "RESULT fails only with the change: $new"; status=1; fi
bazel --nohome_rc shutdown
# The lowest Bazel that the CI covers.
export USE_BAZEL_VERSION=7.4.0
echo "RESULT now with $(bazel --version)"
source "$bench/apple-host-actions-suite.sh"
use
bazel --nohome_rc shutdown
exit "$status"
