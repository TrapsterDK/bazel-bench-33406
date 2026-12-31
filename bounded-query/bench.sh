source "$(dirname "$0")/common.sh"
workspace=$HOME/query-workspace
mkdir "$workspace" "$HOME/bins"
git archive HEAD | tar -x -C "$workspace"
bz build -c opt //src:bazel
cp bazel-bin/src/bazel "$HOME/bins/before"
apply_fix
bz build -c opt //src:bazel
cp bazel-bin/src/bazel "$HOME/bins/after"
bz clean --expunge
sha256sum "$HOME"/bins/*
if cmp -s "$HOME/bins/before" "$HOME/bins/after"; then echo "both binaries are the same"; exit 1; fi
df -h "$HOME"
python3 -I "$D/bench.py" "$HOME/bins/before" "$HOME/bins/after" "$workspace" "$HOME/work" "$shared/repo_cache" 10
