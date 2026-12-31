set -euo pipefail
family=$1
patches=$(cd ../bench/bazel-review/$family && pwd)
root=$PWD
log=$(mktemp)
startup=()
if [[ ${RUNNER_OS:-} == Windows ]]; then
  startup=(--output_base=D:/b --windows_enable_symlinks)
  patches=$(cygpath -m "$patches")
fi

b() {
  local command=$1
  shift
  command bazel ${startup[@]+"${startup[@]}"} "$command" --noannounce_rc "$@"
}

# For the test scripts of the repositories.
bazel() {
  local command=$1
  shift
  command bazel "$command" --noannounce_rc "$@"
}
export -f bazel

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
