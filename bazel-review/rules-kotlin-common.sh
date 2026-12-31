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

use() {
  git reset -q --hard
  git clean -qfd
  local patch
  for patch in "$@"; do git apply "$patches/rules-kotlin-$patch.patch"; done
  echo "=== ${*:-base}"
}

must_pass() {
  echo "--- must pass: $*"
  "$@" >"$log" 2>&1 || { tail -n 200 "$log"; echo "WRONG: failed"; exit 1; }
  grep -E ' (PASSED|SKIPPED|NO STATUS)|^Executed|^INFO: Build' "$log" || tail -n 6 "$log"
}

must_fail() {
  local pattern=$1
  shift
  echo "--- must fail with '$pattern': $*"
  if "$@" >"$log" 2>&1; then tail -n 60 "$log"; echo "WRONG: passed"; exit 1; fi
  grep -E -m 5 -e "$pattern" "$log" || { tail -n 200 "$log"; echo "WRONG: other failure"; exit 1; }
}

unit_tests() { must_pass t -- //src/... "$@"; }
