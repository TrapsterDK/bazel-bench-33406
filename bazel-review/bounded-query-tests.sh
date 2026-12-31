# Runs the tests of a change to depth-bounded queries, and fails unless every target really ran.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
java=//src/test/java/com/google/devtools/build/lib
targets=($java/query2/common:QueryTransitivePackagePreloaderTest $java/query2/engine:AllTests)
if [ "$RUNNER_OS" = Windows ]; then
  # The change on the older base. QueryIntegrationTest has the tag no_windows: it needs UnixFileSystem.
  tree=68ad6295420e8befa6ca3e8fbd60f6907fc12d6b
  flags=()
else
  tree=9a85b3d1fe63aaf434216319ac3027c537f2233b
  targets+=($java/buildtool:QueryIntegrationTest $java/query2/common:QueryPreloadingTest)
  flags=()
  # As in the project's own macOS CI.
  [ "$RUNNER_OS" != macOS ] || flags=(--local_test_jobs=2 --test_timeout=72,360,1080,4320)
fi
git apply --index "$P/../bazel-review/bounded-query.patch" || exit 1
[ "$(git write-tree)" = "$tree" ] || { echo "the patched tree is not the expected one"; exit 1; }

tests ${flags[@]+"${flags[@]}"} "${targets[@]}" > out.log 2>&1
code=$?
cat out.log
logs=$(bz info bazel-testlogs 2>/dev/null | tr -d '\r')
failed=$code
for target in "${targets[@]}"; do
  dir=$logs/$(echo "${target#//}" | tr : /)
  # One line "OK (N tests)" for each shard.
  count=$(find "$dir" -name test.log -exec grep -ahoE '^OK \([0-9]+ tests?\)' {} + 2>/dev/null | tr -dc '0-9\n' | awk '{n += $1} END {print n + 0}')
  if grep -qE "^$target +PASSED in" out.log && [ "$count" -gt 0 ]; then
    echo "RESULT $target ran, $count tests passed"
  else
    echo "RESULT $target BAD: skipped, not run or failed: $(grep -E "^$target +" out.log | tr -s ' ' | tr '\r\n' '  ')"
    failed=1
  fi
done
if [ "$RUNNER_OS" != Windows ]; then
  # The new tests, each with ordered and unordered output.
  source=src/test/java/com/google/devtools/build/lib/buildtool/QueryIntegrationTest.java
  xml=$logs/src/test/java/com/google/devtools/build/lib/buildtool/QueryIntegrationTest/test.xml
  methods=$(grep -oE 'void depthBoundedDeps_[A-Za-z]+' "$source" | cut -d' ' -f2)
  [ -n "$methods" ] || { echo "RESULT BAD: no new tests in $source"; failed=1; }
  for method in $methods; do
    count=$(grep -oE "<testcase name=.$method[^A-Za-z]" "$xml" | wc -l | tr -d ' ')
    echo "RESULT $method: $count cases"
    [ "$count" -ge 2 ] || { echo "RESULT $method BAD"; failed=1; }
  done
fi
echo "RESULT exit=$failed on $RUNNER_OS"
exit "$failed"
