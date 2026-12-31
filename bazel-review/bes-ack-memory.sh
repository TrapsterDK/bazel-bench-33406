# Runs the build event service tests without and with the change. Fails if a target fails with the change or didn't really run.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
patches=$P/../bazel-review
package=src/test/java/com/google/devtools/build/lib/buildeventservice
targets=(BuildEventTransportTest BuildEventServiceTransportGrpcTest)
flags=(--cache_test_results=no --runs_per_test=BuildEventTransportTest@10)
tree=fa962b5a080f071f492ef56e327b6976c7923024
if [ "$RUNNER_OS" = Windows ]; then
  # Current master doesn't build here, so this is an older commit with master's five later changes to these files.
  git apply --index "$patches/bes-ack-memory-windows-base.patch" || exit 1
  tree=0902d8a6dbe1fbdb6f46884bc72a382a00d180a7
else
  # This one has the tag no_windows.
  targets+=(BazelBuildEventServiceModuleTest)
  # As in the project's own macOS CI.
  [ "$RUNNER_OS" != macOS ] || flags+=(--local_test_jobs=2 --test_timeout=72,360,1080,4320)
fi

run() {
  local label=$1 failed=0 logs dir target want got count code
  logs=$(bz info bazel-testlogs 2>/dev/null | tr -d '\r')/$package
  rm -rf "$logs"
  tests "${flags[@]}" "${targets[@]/#///$package:}" > out.log 2>&1
  code=$?
  cat out.log
  [ "$code" = 0 ] || failed=1
  for target in "${targets[@]}"; do
    dir=$logs/$target
    want=10 # runs of the first target, shards of the last
    [ "$target" != BuildEventServiceTransportGrpcTest ] || want=1
    got=$(find "$dir" -name test.log 2>/dev/null | wc -l | tr -d ' ')
    count=$(find "$dir" -name test.log -exec grep -ahoE '^OK \([0-9]+ tests?\)' {} + 2>/dev/null | tr -dc '0-9\n' | awk '{n += $1} END {print n + 0}')
    if grep -qE "^//$package:$target +PASSED in" out.log && [ "$got" = "$want" ] && [ "$count" -gt 0 ]; then
      echo "RESULT $label $target passed, logs=$got tests=$count"
    else
      echo "RESULT $label $target BAD, logs=$got of $want, tests=$count: $(grep -E "^//$package:$target +" out.log | tr -s ' ' | tr '\r\n' '  ')"
      failed=1
    fi
  done
  echo "RESULT $label exit=$code failed=$failed"
  return "$failed"
}

run base
git apply --index "$patches/bes-ack-memory.patch" || exit 1
[ "$(git write-tree)" = "$tree" ] || { echo "the patched tree is not the expected one"; exit 1; }
run change
result=$?
xml=$(bz info bazel-testlogs 2>/dev/null | tr -d '\r')/$package/BuildEventServiceTransportGrpcTest/test.xml
new=largeUnackedEvent_isNotRetainedAndIsResentUnchanged
if grep -q "$new" "$xml"; then echo "RESULT $new ran"; else echo "RESULT $new BAD: did not run"; result=1; fi
echo "RESULT exit=$result on $RUNNER_OS"
exit "$result"
