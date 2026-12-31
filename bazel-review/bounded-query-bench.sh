# Builds Bazel without and with a change to depth-bounded queries, and compares both.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
set -euo pipefail
review=$P/../bazel-review
python3 -I "$review/bounded-query-selftest.py"
workspace=$HOME/query-workspace
mkdir "$workspace" "$HOME/bins"
git archive HEAD | tar -x -C "$workspace"
bz build -c opt //src:bazel
cp bazel-bin/src/bazel "$HOME/bins/before"
git checkout -q -- .
git apply --index "$review/bounded-query.patch"
[ "$(git write-tree)" = 9a85b3d1fe63aaf434216319ac3027c537f2233b ] || { echo "the patched tree is not the expected one"; exit 1; }
bz build -c opt //src:bazel
cp bazel-bin/src/bazel "$HOME/bins/after"
bz clean --expunge
sha256sum "$HOME"/bins/*
if cmp -s "$HOME/bins/before" "$HOME/bins/after"; then echo "both binaries are the same"; exit 1; fi
df -h "$HOME"
python3 -I "$review/bounded-query.py" "$HOME/bins/before" "$HOME/bins/after" "$workspace" "$HOME/work" "$shared/repo_cache" 10
