# Compares the speed of the fork with that of the release candidate it is based on. Both are built here with the
# same options, and neither has an AOT cache.
source "$(dirname "${BASH_SOURCE[0]}")/pairs.sh"
base=220b36d59e63de2472a7eb56fc42f5385eac6642 # 10.0.0rc5
out=C:/speed
smoke=C:/smoke
mkdir -p "$out" "$smoke"
export PYTHONUTF8=1
measure() {
  python "$P/../bazel-review/fork-windows-speed.py" "$1" "$worker" "$2"
}

build_exe() {
  local start=$SECONDS
  bz build -c opt //src:bazel > "$out/build-$1.log" 2>&1 || { tail -100 "$out/build-$1.log"; exit 1; }
  cp -L bazel-bin/src/bazel "$out/$1.exe"
  bazel "${startup[@]}" shutdown
  echo "built $1 from $(git rev-parse HEAD) in $((SECONDS - start)) s, $(stat -c %s "$out/$1.exe") bytes"
}

git fetch -q --depth=1 origin "$base"
git worktree add -q --detach ../base "$base"
# The remote cache of both is the fork's test worker.
bz build -c opt //src/tools/remote:worker > "$out/build-worker.log" 2>&1 || { tail -100 "$out/build-worker.log"; exit 1; }
worker=$(cygpath -m "$PWD/bazel-bin/src/tools/remote/worker.exe")

echo "==== smoke run: both are the released rc5, so it only tests this script"
curl -fsSL -o "$smoke/fork.exe" https://releases.bazel.build/10.0.0/rc5/bazel-10.0.0rc5-windows-x86_64.exe
cp "$smoke/fork.exe" "$smoke/rc5.exe"
measure "$smoke" 1 2>&1 | sed "s/^RESULT/SMOKE/"
echo "smoke run done after $SECONDS s"

build_exe fork
cd ../base
build_exe rc5
nproc
df -h "$out"
echo "==== measurement"
measure "$out" 5
echo "done after $SECONDS s"
