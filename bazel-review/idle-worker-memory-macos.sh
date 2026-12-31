# The worker tests with idle workers ended for memory. Fails unless every target really ran.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
targets=(
  //src/test/java/com/google/devtools/build/lib/worker:WorkerTests
  //src/test/shell/integration:bazel_worker_test
)
mkdir -p "$shared"
git apply --index "$P/../bazel-review/idle-worker-memory.patch" || exit 1
[ "$(git write-tree)" = 1d6128fb59c5b45f9801050cf0a6eeb66873a808 ] || { echo "RESULT BAD: not the expected tree"; exit 1; }

# The flags of Bazel's own macOS CI.
tests --sandbox_writable_path="$shared" --sandbox_default_allow_network=true \
  --local_test_jobs=2 --test_timeout=72,360,1080,4320 "${targets[@]}" > out.log 2>&1
failed=$?
cat out.log
logs=$(bz info bazel-testlogs 2>/dev/null)
for target in "${targets[@]}"; do
  # JUnit prints "OK (N tests)" and the shell tests "PASSED: test_name", in one log per shard.
  count=$(find "$logs/$(echo "${target#//}" | tr : /)" -name test.log -exec cat {} + 2>/dev/null |
    awk '/^OK \([0-9]+ tests?\)/ {gsub(/[^0-9]/, ""); n += $0} /PASSED.*: test_/ {n++} END {print n + 0}')
  if grep -qE "^$target +PASSED in" out.log && [ "$count" -gt 0 ]; then
    echo "RESULT $target passed, $count tests"
  else
    echo "RESULT $target BAD: failed or not run, $count tests passed"
    failed=1
  fi
done
exit "$failed"
