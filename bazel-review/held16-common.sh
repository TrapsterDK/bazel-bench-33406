# Sourced by the scripts of this batch.
set -eu
bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
startup="--nohome_rc"
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
log="$RUNNER_TEMP/log"
status=0

result() { echo "RESULT $1: $2"; [ "$3" = ok ] || status=1; }

b() {
  local command="$1"
  shift
  bazel $startup "$command" $flags "$@"
}

# must_fail NAME EXIT_CODE MESSAGE BAZEL_ARGS...: fails with this exit code and this message.
must_fail() {
  local what="$1" code="$2" message="$3" rc=0
  shift 3
  b "$@" > "$log" 2>&1 || rc=$?
  tail -60 "$log" | cut -c1-1500
  if [ "$rc" = "$code" ] && grep -qF -- "$message" "$log"; then
    result "$what" "fails as expected" ok
  else
    result "$what" "exit $rc, expected $code and '$message'" bad
  fi
}

must_pass() {
  local what="$1" rc=0
  shift
  b "$@" > "$log" 2>&1 || rc=$?
  tail -40 "$log" | cut -c1-1500
  if [ "$rc" = 0 ]; then result "$what" "passes" ok; else result "$what" "exit $rc, expected 0" bad; fi
}
