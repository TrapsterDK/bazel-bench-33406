source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
target=//src/test/java/com/google/devtools/build/lib/server:ServerTests
new=testPrepareForAbruptShutdownClosesPidFile
test_patch=expunge-pid-test
if [ "$RUNNER_OS" = Windows ]; then
  test_patch=expunge-pid-test-windows
else
  sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
  export ANDROID_HOME= ANDROID_NDK_HOME=
fi
result=0

measure() {
  local label=$1 want=$2 logs code summary failed ran verdict=unexpected
  git checkout -q -- src || exit 1
  shift 2
  for p in "$@"; do git apply "$D/$p.patch" || exit 1; done
  echo "VARIANT $label: $(git diff --shortstat)"
  bz build "$target" || { echo "RESULT $label: BUILD FAILED"; exit 1; }
  logs=$(bz info bazel-testlogs 2>/dev/null | tr -d '\r')/src/test/java/com/google/devtools/build/lib/server/ServerTests
  rm -rf "$logs"
  tests --cache_test_results=no "$target"
  code=$?
  summary=$(find "$logs" -name test.log -exec grep -hE '^OK \(|^Tests run: ' {} + | tr -d '\r' | tr '\n' ' ')
  failed=$(find "$logs" -name test.log -exec grep -hE '^[0-9]+\) ' {} + | tr -d '\r' | tr '\n' ' ')
  ran=$(find "$logs" -name test.xml -exec cat {} + | grep -oE "<testcase name=[\"']$new[\"']" | wc -l)
  if [ "$ran" -eq 1 ]; then
    if [ "$want" = pass ] && [ "$code" -eq 0 ]; then verdict=expected; fi
    if [ "$want" = fail ] && [ "$code" -eq 3 ] &&
      [[ $failed =~ ^1\)\ $new\([^\ ]*\ $ ]]; then verdict=expected; fi
  fi
  echo "RESULT $label: $verdict exit=$code new_test_ran=$ran summary=[$summary] failed=[$failed]"
  [ "$verdict" = expected ] || result=1
}

measure without-fix fail "$test_patch"
measure with-fix pass "$test_patch" expunge-pid-fix
exit $result
