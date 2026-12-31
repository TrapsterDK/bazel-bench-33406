# Runs the tests of the prefetcher with the change. Fails if a target fails or ran no tests.
# Only after a failure, runs the same targets without the change for comparison.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
patch=$P/../bazel-review/download-paths.patch
flags=(--cache_test_results=no)
new=()
if [ "$RUNNER_OS" = Linux ]; then
  sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
  export ANDROID_HOME= ANDROID_NDK_HOME=
  targets=(
    //src/test/java/com/google/devtools/build/lib/skyframe/rewinding:RewindingTest
    //src/test/java/com/google/devtools/build/lib/remote:DiskCacheIntegrationTest
    //src/test/java/com/google/devtools/build/lib/remote:RemoteModuleIntegrationTest
  )
  flags+=(--local_test_jobs=2 --test_output=errors --keep_going)
  # Without the shared caches of common.sh, which the test sandbox can't write to.
  tests() { bz test "$@"; }
else
  # As in the project's own macOS CI.
  [ "$RUNNER_OS" != macOS ] || flags+=(--local_test_jobs=2 --test_timeout=72,360,1080,4320)
  targets=(//src/test/java/com/google/devtools/build/lib/remote:RemoteTests)
  new=(
    prefetchFiles_finishedDownloads_retainExecPathsOfInputs
    prefetchFiles_sameFileThroughSymlinkAndDirectly_inExecRoot
    prefetchFiles_sameFileThroughSymlinkAndDirectly_outsideExecRoot
  )
fi

# The number of tests that the logs below a directory report, for JUnit, Python and unittest.bash.
count() {
  find "$1" -name test.log -exec cat {} + 2>/dev/null | tr -d '\r' | sed $'s/\033\\[[0-9;]*m//g' |
    awk '/^OK \([0-9]+ tests?\)/ {gsub(/[^0-9]/, ""); n += $0}
         /^Ran [0-9]+ tests? in / {n += $2}
         /^PASSED: test_/ {n++}
         END {print n + 0}'
}

run() {
  local label=$1 failed=0 root dir target got code name
  root=$(bz info bazel-testlogs 2>/dev/null | tr -d '\r')
  [ -n "$root" ] || exit 1
  for target in "${targets[@]}"; do
    rm -rf "$root/$(echo "${target#//}" | tr : /)"
  done
  tests "${flags[@]}" "${targets[@]}" > out.log 2>&1
  code=$?
  cat out.log
  [ "$code" = 0 ] || failed=1
  for target in "${targets[@]}"; do
    dir=$root/$(echo "${target#//}" | tr : /)
    got=$(count "$dir")
    if grep -qE "^$target +PASSED in" out.log && [ "$got" -gt 0 ]; then
      echo "RESULT $label $target passed, tests=$got"
    else
      echo "RESULT $label $target BAD, tests=$got: $(grep -E "^$target +" out.log | tr -s ' ' | tr '\r\n' '  ')"
      failed=1
    fi
    if [ "$label" = change ]; then
      for name in ${new[@]+"${new[@]}"}; do
        if grep -qE "<testcase name=[\"']$name[\"']" "$dir/test.xml"; then
          echo "RESULT $name ran"
        else
          echo "RESULT $name BAD: did not run"
          failed=1
        fi
      done
    fi
  done
  echo "RESULT $label exit=$code failed=$failed"
  return "$failed"
}

git apply "$patch" || exit 1
run change
result=$?
if [ "$result" != 0 ]; then
  git apply -R "$patch" || exit 1
  run base
fi
echo "RESULT exit=$result on $RUNNER_OS"
exit "$result"
