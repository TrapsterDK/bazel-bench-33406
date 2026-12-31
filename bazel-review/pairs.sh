# shellcheck shell=bash
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
set -euo pipefail
out=$PWD/../pairs-out
mkdir -p "$out"

# usage: fetch_fix FIX [COMMITS], with the commit that is COMMITS before FIX checked out
fetch_fix() {
  local base commits=${2:-1}
  base=$(git rev-parse HEAD)
  git fetch -q --depth=$((commits + 1)) origin "$1"
  if [ "$(git rev-parse "$1~$commits")" != "$base" ]; then
    echo "$1 is not $commits commits after $base"
    exit 1
  fi
}

build() {
  local start=$SECONDS
  bz build -c opt //src:bazel > "$out/build-$1.log" 2>&1 || { tail -100 "$out/build-$1.log"; exit 1; }
  cp bazel-bin/src/bazel "$out/bazel-$1"
  chmod u+w "$out/bazel-$1"
  echo "built $1 from $(git rev-parse HEAD) in $((SECONDS - start)) s, changed files: $(git diff --name-only | tr '\n' ' ')"
  sha256sum "$out/bazel-$1"
}
