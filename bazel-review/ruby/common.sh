set -euo pipefail
patches=$(cd ../bench/bazel-review/ruby && pwd)
root=$PWD
log=$(mktemp)
startup=()
if [[ ${RUNNER_OS:-} == Windows ]]; then
  startup=(--output_base=D:/b)
  patches=$(cygpath -m "$patches")
fi

b() { bazel ${startup[@]+"${startup[@]}"} "$@"; }

use() {
  cd "$root"
  git reset -q --hard
  git clean -qfd
  for patch in "$@"; do git apply "$patches/$patch.patch"; done
  echo "=== ${*:-base}"
}

must_pass() {
  echo "--- must pass: $*"
  "$@" >"$log" 2>&1 || { tail -n 600 "$log"; echo "WRONG: failed"; exit 1; }
  tail -n 6 "$log"
  if [[ "$1 ${2:-}" == "b test" ]]; then
    grep -qE 'out of [1-9][0-9]* tests?: .*pass' "$log" || { echo "WRONG: no tests ran"; exit 1; }
  fi
  echo "RESULT pass: $*"
}

must_fail() {
  local pattern=$1
  shift
  echo "--- must fail with '$pattern': $*"
  if "$@" >"$log" 2>&1; then tail -n 60 "$log"; echo "WRONG: passed"; exit 1; fi
  grep -E -m 5 -e "$pattern" "$log" || { tail -n 600 "$log"; echo "WRONG: other failure"; exit 1; }
  echo "RESULT fails as expected: $*"
}
