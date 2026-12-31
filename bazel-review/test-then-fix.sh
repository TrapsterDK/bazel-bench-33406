# Sourced. fails_then_passes <patch name> <test label> <text of the failure>:
# the test must fail on the checkout plus the test, and pass with the fix.
patches=../bench/bazel-review
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
startup=""
[ "${RUNNER_OS:-}" != Windows ] || startup="--output_user_root=C:/b"

run() {
  local command=$1
  shift
  bazel $startup "$command" $opts "$@"
}

fails_then_passes() {
  local code=0
  git apply "$patches/$1-test.patch"
  run test --test_output=errors "$2" > base.log 2>&1 || code=$?
  tail -n 60 base.log
  # 3: the build worked and a test failed.
  [ "$code" = 3 ] || { echo "ERROR: exit code $code without the fix, not 3"; exit 1; }
  grep -q -- "$3" base.log || { echo "ERROR: failed for another reason"; exit 1; }
  echo "OK: $2 fails without the fix"
  rm base.log
  git apply "$patches/$1-fix.patch"
  run test --test_output=errors "$2"
  echo "OK: $2 passes with the fix"
}
