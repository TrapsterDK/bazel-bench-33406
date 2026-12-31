set -euo pipefail
patches=$(cd ../bench/bazel-review/dotnet-swift && pwd)
root=$PWD
log=$(mktemp)
startup=()
common_flags=()
always=()
if [[ ${RUNNER_OS:-} == Windows ]]; then
  startup=(--output_base=D:/b)
  patches=$(cygpath -m "$patches")
fi

b() {
  local command=$1
  shift
  bazel ${startup[@]+"${startup[@]}"} "$command" --noannounce_rc --color=no --curses=no \
    ${common_flags[@]+"${common_flags[@]}"} "$@"
}

# swift.sh replaces this on Windows.
stop_workers() { :; }

use() {
  cd "$root"
  stop_workers
  git reset -q --hard
  git clean -qfd
  local patch
  for patch in ${always[@]+"${always[@]}"} "$@"; do git apply "$patches/$patch.patch"; done
  echo "=== ${*:-base}"
}

must_pass() {
  echo "--- must pass: $*"
  "$@" >"$log" 2>&1 || { tail -n 150 "$log"; echo "WRONG: failed"; exit 1; }
  tail -n 6 "$log"
}

must_fail() {
  local pattern=$1
  shift
  echo "--- must fail with '$pattern': $*"
  if "$@" >"$log" 2>&1; then tail -n 60 "$log"; echo "WRONG: passed"; exit 1; fi
  grep -E -m 5 -e "$pattern" "$log" || { tail -n 150 "$log"; echo "WRONG: other failure"; exit 1; }
}

# Prints the targets that failed. Fails itself if the run ended in another way
# than with failed targets.
failed_targets() {
  local status=0
  "$@" >"$log" 2>&1 || status=$?
  [[ $status == [013] ]] || { tail -n 150 "$log" >&2; echo "WRONG: exit code $status" >&2; return 1; }
  {
    grep -E '^//[^ ]+ .*(FAILED|TIMEOUT|NO STATUS)' "$log" | cut -d' ' -f1
    sed -nE "s/.*(Analysis of target|Building) '?(@*\/\/[^' ]+)'? .*failed.*/\2/p" "$log"
  } | sort -u >"$log.targets" || true
  if [[ $status != 0 && ! -s $log.targets ]]; then
    tail -n 150 "$log" >&2
    echo "WRONG: failed without a failed target" >&2
    return 1
  fi
  tail -n 6 "$log" >&2
  cat "$log.targets"
}

# no_new_failures <patches before> <patches after> <command>: the command may
# fail with the second list only for targets that fail with the first as well.
no_new_failures() {
  local before=$1 after=$2 with without new
  shift 2
  use $after
  echo "--- no new failures: $*"
  with=$(failed_targets "$@")
  [[ -n $with ]] || return 0
  cp "$log" "$log.with"
  use $before
  without=$(failed_targets "$@")
  printf 'failed with the change:\n%s\nfailed without it:\n%s\n' "$with" "$without"
  new=$(comm -23 <(echo "$with") <(echo "$without"))
  [[ -z $new ]] || { tail -n 200 "$log.with"; printf 'WRONG: new failures:\n%s\n' "$new"; exit 1; }
}
