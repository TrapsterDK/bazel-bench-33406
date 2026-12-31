# Functions of the rules-rust-cfg-env-{bb,hb}*.sh rows. `name` selects the patches, which apply in the order
# live (the head that the PR has now), test, fix. `before` is the new test without our commit.
set -eu
export USE_BAZEL_VERSION=9.1.0
patches="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
log="$RUNNER_TEMP/log"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }
apply() { git apply "$patches/$name-$1.patch"; }

run() {
  local command="$1"
  shift
  if [ "$command" = test ]; then set -- --nocache_test_results "$@"; fi
  rc=0
  bazel --nohome_rc "$command" $flags "$@" > "$log" 2>&1 || rc=$?
  tail -40 "$log" | cut -c1-1500
}

# must_fail NAME MESSAGE_REGEX BAZEL_ARGS...
must_fail() {
  local what="$1" message="$2"
  shift 2
  run "$@"
  if [ "$rc" = 1 ] && grep -q -- "$message" "$log"; then
    result "$what" "fails as expected" "fails as expected"
  else
    result "$what" "exit $rc, expected 1 and '$message'" "fails as expected"
  fi
}

must_pass() {
  local what="$1"
  shift
  run "$@"
  [ "$rc" = 0 ] || grep -E '^(ERROR|FAIL)|FAILED' "$log" | head -40 | cut -c1-1500 || true
  result "$what" "exit $rc" "exit 0"
}

# ran LABEL_REGEX: the last command ran and passed at least one such test.
ran() {
  local count
  count="$(grep -cE "^$1 +PASSED in " "$log" || true)"
  echo "$count tests passed for $1"
  if [ "$count" -gt 0 ]; then
    result "tests ran for $1" "yes" "yes"
  else
    result "tests ran for $1" "none" "yes"
  fi
}

finish() {
  bazel --nohome_rc shutdown
  [ "$status" = 0 ] && echo "RESULT ALL OK"
  exit "$status"
}

package=//test/cargo_build_script/target_cfg
bootstrap="--//rust/settings:extra_rustc_env=RUSTC_BOOTSTRAP=1 --//rust/settings:extra_rustc_flags=-Zshare-generics=y"
pipelined="--//rust/settings:pipelined_compilation --//rust/settings:extra_rustc_flags=-Zshare-generics=y"
rejected='the option .Z. is only accepted on the nightly compiler'
