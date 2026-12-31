set -euo pipefail
patches=$(cd ../bench/bazel-review/small-fixes && pwd)
root=$PWD
log=$(mktemp)
out=$(mktemp)
startup=()
if [[ ${RUNNER_OS:-} == Windows ]]; then
  startup=(--output_base=D:/b)
  patches=$(cygpath -m "$patches")
fi

b() {
  local command=$1
  shift
  bazel ${startup[@]+"${startup[@]}"} "$command" --noannounce_rc --color=no --curses=no "$@"
}

use() {
  cd "$root"
  git reset -q --hard
  git clean -qfd
  for patch in "$@"; do git apply "$patches/$patch.patch"; done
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
