# apple_support module map: layering_check compiles with another Xcode, and the shell tests of the CI.
# 1. For every other Xcode on the machine, builds with only --action_env=DEVELOPER_DIR, with
#    --host_action_env as well, and with neither, on the base, with the change and with the legacy
#    toolchain. Nothing that builds on the base may fail with the change.
# 2. The shell tests of the CI with the change, with both toolchains.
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
bazel --version
selected="$(cd "$(xcode-select -p)" && pwd -P)"
echo "selected Xcode $selected"
sdk=Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/usr/include
clang=Toolchains/XcodeDefault.xctoolchain/usr/lib/clang
# The names of the top headers of the macOS SDK and of clang itself.
headers() { { ls "$1/$sdk"; ls "$1/$clang"/*/include; } | grep -E '^[A-Za-z0-9_]+\.h$' | sort -u; }

# probe DEVELOPER_DIR: a common C probe, and one probe for each of 3 headers that only this Xcode has.
probe() {
  local header n=0
  targets="//test/layering_check:good_layering_check //test/layering_check:good_layering_check_objc //probe:basic"
  mkdir -p probe
  echo 'load("@rules_cc//cc:defs.bzl", "cc_library")' > probe/BUILD
  echo 'package(features = ["layering_check"])' >> probe/BUILD
  printf '#include <stddef.h>\n#include <stdio.h>\nint basic(void) { return 0; }\n' > probe/basic.c
  echo 'cc_library(name = "basic", srcs = ["basic.c"], copts = ["-H"])' >> probe/BUILD
  for header in $(comm -13 <(headers "$selected") <(headers "$1") | head -3); do
    n=$((n + 1))
    printf '#include <%s>\nint only%s(void) { return 0; }\n' "$header" "$n" > "probe/only$n.c"
    echo "cc_library(name = \"only$n\", srcs = [\"only$n.c\"])" >> probe/BUILD
    targets="$targets //probe:only$n"
    echo "//probe:only$n includes $header"
  done
}

# compile NAME DEVELOPER_DIR RULES_BASED FLAG...: which targets fail.
compile() {
  local name="$1" developer="$2" rules_based="$3" target rc failed=""
  shift 3
  for target in $targets; do
    rc=0
    b build --repo_env=APPLE_SUPPORT_RULES_BASED_TOOLCHAIN=$rules_based "$@" "$target" > "$log" 2>&1 || rc=$?
    if [ "$rc" != 0 ]; then
      failed="$failed $target"
      echo "--- $name $target: exit $rc"
      grep -E 'error:|ERROR' "$log" | head -4 | cut -c1-500 || true
    fi
    if [ "$target" = //probe:basic ]; then
      echo "--- $name reads:"
      grep -E '^\.+ .*/(stddef|stdio)\.h$' "$log" | head -2 || echo "no header list"
    fi
  done
  echo "$failed" | tr ' ' '\n' | sed '/^$/d' | sort > "$out/$name"
  echo "RESULT $label, $name: $(wc -l < "$out/$name" | tr -d ' ') of $(echo $targets | wc -w | tr -d ' ') targets fail:$failed"
}

tried=0
seen=" $selected "
for xcode in /Applications/Xcode*.app; do
  developer="$(cd "$xcode/Contents/Developer" && pwd -P)"
  case "$seen" in *" $developer "*) continue ;; esac
  seen="$seen$developer "
  tried=$((tried + 1))
  label="$(echo "$developer" | cut -d/ -f3), clang $(ls "$developer/$clang" | tr '\n' ' ')"
  only="--action_env=DEVELOPER_DIR=$developer"
  both="$only --host_action_env=DEVELOPER_DIR=$developer"
  for variant in base change; do
    if [ "$variant" = base ]; then use; else use test fix; fi
    probe "$developer"
    compile "$variant-only" "$developer" 1 $only
    compile "$variant-both" "$developer" 1 $both
    if [ "$variant" = base ]; then compile legacy-only "$developer" 0 $only; fi
    # The control: with the selected Xcode the common targets must build.
    targets="//test/layering_check:good_layering_check //test/layering_check:good_layering_check_objc //probe:basic"
    compile "$variant-none" "$developer" 1
    if [ -s "$out/$variant-none" ]; then echo "RESULT $label, $variant: the control fails"; status=1; fi
  done
  for flags_kind in only both; do
    new=$(comm -13 "$out/base-$flags_kind" "$out/change-$flags_kind" | tr '\n' ' ')
    if [ -n "$new" ]; then
      echo "RESULT $label, $flags_kind: FAILS ONLY WITH THE CHANGE: $new"; status=1
    else
      echo "RESULT $label, $flags_kind: nothing fails only with the change"
    fi
  done
done
echo "RESULT tried $tried other Xcodes"
[ "$tried" -gt 0 ] || status=1

shell_test() {
  local variant="$1" rules_based="$2" script="$3" rc=0 passed
  BAZEL_EXTRA_ARGS="--repo_env=APPLE_SUPPORT_RULES_BASED_TOOLCHAIN=$rules_based" \
    "test/shell/$script" > "$log" 2>&1 || rc=$?
  passed=$(grep -cE 'PASSED.*: test_' "$log" || true)
  expected=$(grep -c '^function test_' "test/shell/$script")
  echo "RESULT $script, $variant, rules based toolchain $rules_based: exit $rc, $passed of $expected passed"
  [ "$rc" = 0 ] && [ "$passed" = "$expected" ] || { tail -60 "$log" | cut -c1-400; return 1; }
}
for rules_based in 1 0; do
  for script in layering_check_test.sh header_parsing_test.sh coverage_test.sh toolchain_flags_test.sh; do
    use test fix
    if ! shell_test change "$rules_based" "$script"; then
      use
      # A test that also fails on the base says nothing about the change.
      if shell_test base "$rules_based" "$script"; then status=1; else echo "RESULT $script fails on the base too"; fi
    fi
  done
done
use
bazel --nohome_rc shutdown
exit "$status"
