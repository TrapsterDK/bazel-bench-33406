# Builds Bazel without the changes (base), with the first (group) and with both (dirs), runs the tests, then compares the three.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
set -euo pipefail
patches=$P/../bazel-review/important-outputs
java=//src/test/java/com/google/devtools/build/lib
if [ "$RUNNER_OS" = Windows ]; then
  exe=.exe
  python=python
  out=C:/m
  vfs=("$java/windows:windows-tests")
else
  exe=
  python=python3
  out=$HOME/m
  vfs=("$java/vfs:VfsTests" --test_filter=JavaIoFileSystemTest)
fi
export PYTHONUTF8=1
mkdir -p "$out"
failed=0

build() {
  local start=$SECONDS name=$1
  shift
  bz build -c opt //src:bazel "$@" > "$out/build-$name.log" 2>&1 || { tail -100 "$out/build-$name.log"; exit 1; }
  cp -L bazel-bin/src/bazel "$out/bazel-$name$exe"
  chmod u+wx "$out/bazel-$name$exe"
  echo "built $name in $((SECONDS - start)) s, changed files: $(git diff --name-only | tr '\n' ' ')"
}

# The number of tests that the logs of a target from the current check report.
# Its configuration, and so its testlogs folder, can differ from the one that bazel info prints.
tests_run() {
  local root target
  root=$(bz info output_path 2>/dev/null | tr -d '\r')
  target=$(echo "${1#//}" | tr : /)
  find "$root"/*/testlogs/"$target" -name test.log -newer "$out/check-start" \
    -exec grep -ahoE '^(OK \([0-9]+ test|Ran [0-9]+ test)' {} + |
    tr -dc '0-9\n' | awk '{n += $1} END {print n + 0}'
}

check() {
  local label=$1 want=$2 code=0
  shift 2
  touch "$out/check-start"
  tests -c opt --cache_test_results=no --test_sharding_strategy=disabled "$@" > "$out/test.log" 2>&1 || code=$?
  if [ "$want" = fail ]; then
    # Exit code 3 means that the tests were built and failed.
    if [ "$code" = 3 ] && grep -q 'externalSourceFiles_prefetchedTogether' "$out/test.log"; then
      echo "RESULT $label fails as expected"
      return
    fi
  elif [ "$code" = 0 ] && [ "$(tests_run "$1")" -gt 0 ]; then
    echo "RESULT $label passed, $(tests_run "$1") tests: $(grep -E '^//.+ PASSED' "$out/test.log" | tr -s ' ' | tr '\r\n' '  ')"
    return
  fi
  echo "RESULT $label BAD exit=$code"
  tail -150 "$out/test.log"
  failed=1
}

handler=("$java/remote:RemoteTests" --test_filter=RemoteImportantOutputHandlerTest)
build base //src/tools/remote:worker //src/tools/remote:worker_deploy.jar
worker=$(bz info -c opt bazel-bin 2>/dev/null | tr -d '\r')/src/tools/remote/worker$exe
"$python" -I "$patches/measure.py" --quick "$out/quick" "$worker" "base=$out/bazel-base$exe"

git apply --include='src/test/*' "$patches/group.patch"
check "handler test without the change" fail "${handler[@]}"
git apply --exclude='src/test/*' "$patches/group.patch"
check "handler test with the change" pass "${handler[@]}"
build group
git apply "$patches/existing-dirs.patch"
build dirs
check "file system tests" pass "${vfs[@]}"
check "remote repo contents cache tests" pass //src/test/py/bazel:remote_repo_contents_cache_test --test_sharding_strategy=explicit
bazel ${startup[@]+"${startup[@]}"} shutdown --noannounce_rc

"$python" -I "$patches/measure.py" "$out/full" "$worker" \
  "base=$out/bazel-base$exe" "group=$out/bazel-group$exe" "dirs=$out/bazel-dirs$exe" || failed=1
echo "RESULT failed=$failed on $RUNNER_OS after $SECONDS s"
exit "$failed"
