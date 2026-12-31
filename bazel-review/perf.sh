# shellcheck shell=bash
source "$(dirname "${BASH_SOURCE[0]}")/pairs.sh"
smoke_version=9.4.0

# usage: compare FIX SCRIPT [COMMITS], with the commit that is COMMITS before FIX checked out
compare() {
  local script=$P/../bazel-review/$2
  curl -fsSL -o "$out/bazel-smoke" \
    "https://github.com/bazelbuild/bazel/releases/download/$smoke_version/bazel-$smoke_version-linux-x86_64"
  chmod +x "$out/bazel-smoke"
  python3 "$script" --smoke "$out/bazel-smoke" "$out/bazel-smoke" "$out/smoke"
  echo "smoke run done after $SECONDS s"
  fetch_fix "$1" "${3:-1}"
  build base
  git checkout -q "$1"
  build fix
  bazel shutdown
  nproc
  free -m
  df -h "$out"
  python3 "$script" "$out/bazel-base" "$out/bazel-fix" "$out/measure"
  echo "done after $SECONDS s"
}
