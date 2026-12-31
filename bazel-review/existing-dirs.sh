# Builds Bazel without (base) and with only existing-dirs.patch (dirs-alone), runs the file system tests, then times the download case.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
set -euo pipefail
files=$P/../bazel-review/important-outputs
java=//src/test/java/com/google/devtools/build/lib
out=C:/m
export PYTHONUTF8=1
mkdir -p "$out"
failed=0

build() {
  local start=$SECONDS name=$1
  shift
  bz build -c opt //src:bazel "$@" > "$out/build-$name.log" 2>&1 || { tail -100 "$out/build-$name.log"; exit 1; }
  cp -L bazel-bin/src/bazel "$out/bazel-$name.exe"
  chmod u+wx "$out/bazel-$name.exe"
  echo "built $name in $((SECONDS - start)) s, changed files: $(git diff --name-only | tr '\n' ' ')"
}

# Runs a target and keeps its test.xml as <name>.xml. Its configuration can differ from the one that bazel info prints.
run_tests() {
  local name=$1 target=$2 code=0 root xml
  shift 2
  touch "$out/start"
  tests -c opt --cache_test_results=no --test_sharding_strategy=disabled "$target" "$@" > "$out/$name.log" 2>&1 || code=$?
  root=$(bz info output_path 2>/dev/null | tr -d '\r')
  xml=$(find "$root"/*/testlogs/"$(echo "${target#//}" | tr : /)" -name test.xml -newer "$out/start" | head -1) || true
  echo "TESTS $name exit=$code"
  if [ -n "$xml" ]; then
    cp "$xml" "$out/$name.xml"
  else
    tail -100 "$out/$name.log"
  fi
}

# JavaIoFileSystemTest has the createDirectory tests. Its target is tagged no_windows, so some tests can fail here
# without the change, too: what counts is that the change makes no difference.
run_all_tests() {
  run_tests "vfs-$1" "$java/vfs:VfsTests" --test_filter=JavaIoFileSystemTest
  run_tests "windows-tests-$1" "$java/windows:windows-tests"
}

# Reading the CPU time is the one part that only works on this system: check it before the long builds.
python -I -c "import os, runpy, sys; print('CPU time', runpy.run_path(sys.argv[1])['cpu_seconds'](os.getpid()))" "$files/measure.py"
build base //src/tools/remote:worker //src/tools/remote:worker_deploy.jar
worker=$(bz info -c opt bazel-bin 2>/dev/null | tr -d '\r')/src/tools/remote/worker.exe
python -I "$files/measure.py" --quick --download-only "$out/quick" "$worker" "base=$out/bazel-base.exe"
run_all_tests base

git apply "$files/existing-dirs.patch"
build dirs-alone
run_all_tests dirs-alone
for suite in vfs windows-tests; do
  python -I "$P/../bazel-review/compare-tests.py" "$suite" "$out/$suite-base.xml" "$out/$suite-dirs-alone.xml" || failed=1
done
bazel "${startup[@]}" shutdown --noannounce_rc

python -I "$files/measure.py" --download-only "$out/full" "$worker" \
  "base=$out/bazel-base.exe" "dirs-alone=$out/bazel-dirs-alone.exe" || failed=1
echo "RESULT failed=$failed on $RUNNER_OS after $SECONDS s"
exit "$failed"
