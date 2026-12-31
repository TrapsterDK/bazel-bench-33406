# shellcheck shell=bash
source "$(dirname "${BASH_SOURCE[0]}")/pairs.sh"
smoke_version=9.4.0

# usage: compare FIX SCRIPT [COMMITS], with the commit that is COMMITS before FIX checked out
#        compare FIX.patch SCRIPT, with the commit that the patch applies to checked out
compare() {
  local script=$P/../bazel-review/$2
  curl -fsSL -o "$out/bazel-smoke" \
    "https://github.com/bazelbuild/bazel/releases/download/$smoke_version/bazel-$smoke_version-linux-x86_64"
  chmod +x "$out/bazel-smoke"
  python3 "$script" --smoke "$out/bazel-smoke" "$out/bazel-smoke" "$out/smoke"
  echo "smoke run done after $SECONDS s"
  if [[ $1 == *.patch ]]; then
    git apply --check "$P/../bazel-review/$1"
  else
    fetch_fix "$1" "${3:-1}"
  fi
  build base
  if [[ $1 == *.patch ]]; then
    git apply "$P/../bazel-review/$1"
  else
    git checkout -q "$1"
  fi
  build fix
  bazel shutdown
  nproc
  free -m
  df -h "$out"
  python3 "$script" "$out/bazel-base" "$out/bazel-fix" "$out/measure"
  echo "done after $SECONDS s"
}
