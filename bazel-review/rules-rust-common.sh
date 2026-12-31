# Helpers of the rules-rust-*.sh scripts. `name` selects the two patches.
set -eu
export USE_BAZEL_VERSION=9.1.0
bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
startup="--nohome_rc"
if [ "${RUNNER_OS:-}" = Windows ]; then
  bench="$(cygpath -m "$bench")"
  startup="$startup --output_base=C:/b --windows_enable_symlinks"
fi
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
log="$RUNNER_TEMP/log"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

# must_fail NAME EXIT_CODE MESSAGE_REGEX BAZEL_ARGS...: fails with this exit code and this message.
must_fail() {
  local what="$1" code="$2" message="$3" command="$4" rc=0
  shift 4
  bazel $startup "$command" $flags "$@" > "$log" 2>&1 || rc=$?
  tail -40 "$log" | cut -c1-1500
  if [ "$rc" = "$code" ] && grep -q -- "$message" "$log"; then
    result "$what" "fails as expected" "fails as expected"
  else
    result "$what" "exit $rc, expected $code and '$message'" "fails as expected"
  fi
}

must_pass() {
  local what="$1" command="$2" rc=0
  shift 2
  bazel $startup "$command" $flags "$@" || rc=$?
  result "$what" "exit $rc" "exit 0"
}

apply() { git apply "$bench/$name-$1.patch"; }

finish() {
  bazel $startup shutdown
  exit "$status"
}
