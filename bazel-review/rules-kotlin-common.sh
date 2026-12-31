set -euo pipefail
patches=$(cd ../bench/bazel-review && pwd)
log=$(mktemp)
startup=()
if [[ ${RUNNER_OS:-} == Windows ]]; then
  startup=(--output_user_root=C:/b)
  patches=$(cygpath -m "$patches")
fi

b() {
  local command=$1
  shift
  bazel ${startup[@]+"${startup[@]}"} "$command" --noannounce_rc --color=no --curses=no \
    --show_progress_rate_limit=60 "$@"
}

t() { b test --test_output=errors "$@"; }

# Stops the server first: on Windows a worker keeps a jar open that the next build replaces.
use() {
  bazel ${startup[@]+"${startup[@]}"} shutdown
  git reset -q --hard
  git clean -qfd
  local patch
  for patch in "$@"; do git apply "$patches/rules-kotlin-$patch.patch"; done
  echo "=== ${*:-base}"
}

report() {
  grep -E -A 25 -e '^[0-9]+\) |^ERROR|^FAIL: ' "$log" | head -n 300 || true
  tail -n 40 "$log"
}

must_pass() {
  echo "--- must pass: $*"
  "$@" >"$log" 2>&1 || { report; echo "WRONG: failed"; exit 1; }
  grep -E ' (PASSED|SKIPPED|NO STATUS)|^Executed|^INFO: Build' "$log" || tail -n 6 "$log"
}

must_fail() {
  local pattern=$1
  shift
  echo "--- must fail with '$pattern': $*"
  if "$@" >"$log" 2>&1; then tail -n 60 "$log"; echo "WRONG: passed"; exit 1; fi
  grep -E -m 5 -e "$pattern" "$log" || { report; echo "WRONG: other failure"; exit 1; }
}

# The test methods and labels in the log that failed, without numbers and times.
failures() {
  { grep -E '^[0-9]+\) |^//[^ ]+ +(\(cached\) )?(FAILED|TIMEOUT|NO STATUS)' "$log" || true; } |
    tr -d '\r' | sed -E 's/^[0-9]+\) //; s/\(cached\) //; s/ in [0-9.]+s.*//; s/ +/ /g' | LC_ALL=C sort -u
}

# Failures that the base has too are printed but accepted. Leaves the base checked out after a failure.
unit_tests() {
  echo "--- must pass, or fail like the base: //src/..."
  if t --keep_going //src/... >"$log" 2>&1; then grep '^Executed' "$log"; return; fi
  report
  failures >"$log.failed"
  local labels
  labels=$(grep -o '^//[^ ]*' "$log.failed") || { echo "WRONG: no test result"; exit 1; }
  use
  t --keep_going $labels >"$log" 2>&1 || report
  failures >"$log.failed-base"
  if LC_ALL=C comm -23 "$log.failed" "$log.failed-base" | grep .; then
    echo "WRONG: the base does not have the failures above"
    exit 1
  fi
  echo "OK: the base has the same failures:"
  cat "$log.failed"
}

# Every example starts its own Bazel server, so one at a time. Logs what is left of memory and disk.
examples() {
  while sleep 60; do
    echo "$(date +%T) available: $(awk '/^MemAvailable/ { print int($2 / 1024) }' /proc/meminfo) MiB memory," \
      "$(($(df -m --output=avail . | tail -n 1))) MiB disk"
  done &
  trap "kill $!" EXIT
  t --keep_going --local_test_jobs=1 //examples:all
}
