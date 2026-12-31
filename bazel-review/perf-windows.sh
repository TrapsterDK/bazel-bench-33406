# shellcheck shell=bash
source "$(dirname "${BASH_SOURCE[0]}")/pairs.sh"
export PYTHONUTF8=1
python -m pip install --quiet psutil==7.1.0
out=C:/perf
mkdir -p "$out"

smoke() {
  curl -fsSL -o "$out/bazel-smoke.exe" \
    https://github.com/bazelbuild/bazel/releases/download/9.4.0/bazel-9.4.0-windows-x86_64.exe
  python "$P/../bazel-review/$1" --smoke "$out/bazel-smoke.exe" "$out/bazel-smoke.exe" "$out/smoke"
  echo "smoke run done after $SECONDS s"
}

build_exe() {
  local start=$SECONDS
  bz build -c opt //src:bazel > "$out/build-$1.log" 2>&1 || { tail -100 "$out/build-$1.log"; exit 1; }
  cp -L bazel-bin/src/bazel "$out/bazel-$1.exe"
  echo "built $1 in $((SECONDS - start)) s, changed files: $(git diff --name-only | tr '\n' ' ')"
  sha256sum "$out/bazel-$1.exe"
}

measure() {
  bazel "${startup[@]}" shutdown
  nproc
  df -h "$out"
  python "$P/../bazel-review/$1" "$out/bazel-base.exe" "$out/bazel-fix.exe" "$out/measure"
  echo "done after $SECONDS s"
}
