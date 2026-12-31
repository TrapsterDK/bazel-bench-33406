# Helpers of the llvm-tool-hard-links-*.sh scripts. They run the release macro
# on a given llvm binary instead of a built one.
set -euo pipefail
bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export MSYS2_ARG_CONV_EXCL='*'
startup=()
if [[ "${RUNNER_OS:-}" == Windows ]]; then
  bench="$(cygpath -m "$bench")"
  startup=(--output_base=C:/b)
fi
status=0

result() { echo "RESULT $1: $2"; }
wrong() { echo "RESULT $1: WRONG, $2"; status=1; }

b() {
  local command="$1"
  shift
  bazel ${startup[@]+"${startup[@]}"} "$command" --noannounce_rc --color=no --curses=no "$@"
}

must_pass() {
  local what="$1" rc=0
  shift
  "$@" || rc=$?
  if [[ "$rc" == 0 ]]; then result "$what" passes; else wrong "$what" "exit $rc"; fi
}

apply_fix() { git apply "$bench/llvm-tool-hard-links.patch"; }

# stub_llvm: makes the release macro pack //repack:llvm.exe and one stub header.
stub_llvm() {
  sed -i -e 's|//toolchain/bootstrap/stage3:llvm"|//repack:llvm.exe"|' \
    -e 's|^_BUILTIN_HEADERS = .*|_BUILTIN_HEADERS = "//repack:stub.h"|' \
    prebuilt/llvm/llvm_release.bzl
  grep -c '//repack:' prebuilt/llvm/llvm_release.bzl | grep -qx 2
}

finish() {
  b shutdown || true
  exit "$status"
}
