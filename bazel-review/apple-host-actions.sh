# apple_support: does making the layering check module map once for all platforms save time?
# 1. The new test fails on the base and passes with the change.
# 2. The compiles get the same module map as before, also with another Xcode in --xcode_version.
#    What another Xcode in --action_env=DEVELOPER_DIR does is only printed.
# 3. Four variants (base, change, each also with the faster script of apple_support#725) build for
#    three platforms, clean, without a cache or path mapping: a warm-up and six rounds.
#    The base must make the map more than once, the change exactly once.
# 4. The layering check shell test and the path stripping targets of the CI, with both toolchains.
# 5. The tests of apple_support#723 together with the change.
# 6. All tests on the base and with the change: no test may fail only with the change.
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

# 2: the content of the module map that the compiles read.
module_map() {
  local variant="$1" kind="$2" rc=0 target file
  shift 2
  target=//crosstool:generate_layering_check_modulemap
  [ "$variant" = base ] || target=//crosstool:exec_layering_check_modulemap
  b build "$@" "$target" > "$log" 2>&1 || rc=$?
  file=$(b cquery "$@" --output=files "$target" 2> /dev/null | tail -1)
  if [ "$rc" != 0 ] || [ ! -s "$file" ]; then
    tail -40 "$log"
    echo "RESULT module map, $variant, $kind Xcode: exit $rc, file '$file'"; status=1
    return
  fi
  cp -f "$file" "$out/$variant-$kind.modulemap"
}
selected="$(cd "$(xcode-select -p)" && pwd -P)"
other=""
for xcode in /Applications/Xcode*.app; do
  developer="$(cd "$xcode/Contents/Developer" && pwd -P)"
  [ "$developer" = "$selected" ] || other="$developer"
done
echo "selected Xcode $selected, other Xcode $other"
# Bazel names an Xcode 26.1 with build 17B55 "26.1.0.17B55".
other_version=$(DEVELOPER_DIR="$other" xcodebuild -version | awk '/^Xcode/ { v = $2 } /^Build/ { b = $3 }
  END { n = split(v, p, "."); while (n++ < 3) v = v ".0"; print v "." b }')
echo "other Xcode version $other_version"
for variant in base change; do
  if [ "$variant" = base ]; then use; else use fix; fi
  module_map "$variant" default
  module_map "$variant" other "--xcode_version=$other_version"
  module_map "$variant" env "--action_env=DEVELOPER_DIR=$other"
  module_map "$variant" bothenv "--action_env=DEVELOPER_DIR=$other" "--host_action_env=DEVELOPER_DIR=$other"
done
for kind in default other bothenv; do
  if [ -s "$out/base-$kind.modulemap" ] && cmp "$out/base-$kind.modulemap" "$out/change-$kind.modulemap"; then
    echo "RESULT module map, $kind Xcode: same as before, $(wc -l < "$out/base-$kind.modulemap" | tr -d ' ') lines"
  else
    echo "RESULT module map, $kind Xcode: differs or missing"; status=1
  fi
done
if cmp -s "$out/base-default.modulemap" "$out/base-other.modulemap"; then
  echo "RESULT both Xcodes give the same module map, so the comparison says nothing about the Xcode"; status=1
fi
missing=$(diff "$out/base-env.modulemap" "$out/change-env.modulemap" | grep -c '^<' || true)
echo "NOTE only --action_env=DEVELOPER_DIR: the map of the change lacks $missing headers of that Xcode"

targets="//test/test_data:ios_binary //test/test_data:watch_binary //test/test_data:macos_binary"
build() {
  local variant="$1" rc=0
  shift
  use "$@"
  b clean > /dev/null 2>&1
  b build --disk_cache= --execution_log_json_file="$RUNNER_TEMP/exec.json" $targets > "$log" 2>&1 || rc=$?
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
  case "$variant" in
    base*) [ "$count" -gt 1 ] || { echo "RESULT $round $variant: expected more than 1 run of the module map"; status=1; } ;;
    change*) [ "$count" = 1 ] || { echo "RESULT $round $variant: expected exactly 1 run of the module map"; status=1; } ;;
  esac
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
  # Bad includes must still be rejected.
  rc=0
  BAZEL_EXTRA_ARGS="--repo_env=APPLE_SUPPORT_RULES_BASED_TOOLCHAIN=$rules_based" \
    test/shell/layering_check_test.sh > "$log" 2>&1 || rc=$?
  passed=$(grep -cE 'PASSED.*: test_' "$log" || true)
  echo "RESULT layering check shell test, rules based toolchain $rules_based: exit $rc, $passed passed"
  if [ "$rc" != 0 ] || [ "$passed" != 2 ]; then tail -40 "$log"; status=1; fi
done
use 723 test fix
rc=0
b test --keep_going //test:apple_genrule_platform_tests //test:compiling //test/layering_check/... > "$log" 2>&1 || rc=$?
tail -30 "$log" | cut -c1-400
passed=$(grep -cE '^//.* PASSED' "$log" || true)
clt=$(grep -cE '^//test:.*_(modulemap_clt|clt_env)_test .*PASSED' "$log" || true)
echo "RESULT with #723: exit $rc, $passed passed, $clt of its 2 new tests passed"
[ "$rc" = 0 ] && [ "$clt" = 2 ] || status=1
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
