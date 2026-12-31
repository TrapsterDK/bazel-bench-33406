# go_test fails if there is nothing to run, on top of the stacked PR.
# Every test that fails with the change runs again alone, on the base and then
# with the change. Only one that passes on the base and fails with the change
# makes the row red.
set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
fix=$(realpath "$patches/rules-go-empty-test-fix.patch")
new=//tests/core/go_test:empty_test
fails_then_passes rules-go-empty-test $new "expected bazel test to fail with exit code 3"
echo "RESULT $new: fails on the base, passes with the change"

root=$PWD
status=0
alone="--nocache_test_results --local_test_jobs=1 --test_output=errors"

# check <name> <directory> <bazel test arguments>: runs the tests with the change.
check() {
  local name=$1 dir=$2 log=$RUNNER_TEMP/$1.log code=0 passed failed t base change
  shift 2
  cd "$dir"
  run test --keep_going --test_output=errors "$@" 2>&1 | tee "$log" || code=$?
  passed=$(grep -cE '^//[^ ]+ +(\(cached\) +)?PASSED' "$log" || true)
  failed=$(sed -nE 's/^(\/\/[^ ]+) +(\(cached\) +)?(FAILED|TIMEOUT|FLAKY|NO STATUS|INCOMPLETE).*/\1/p' "$log" | sort -u)
  echo "RESULT $name with the change: exit $code, $passed passed, failing: ${failed:-none}"
  # 3: the build worked and a test failed.
  case $code in 0 | 3) ;; *) echo "RESULT $name: ERROR, not every test was built and run"; status=1 ;; esac
  [ "$passed" -gt 0 ] || { echo "RESULT $name: ERROR, no test ran"; status=1; }
  [ "$code" != 3 ] || [ -n "$failed" ] || { echo "RESULT $name: ERROR, can't read the failing tests"; status=1; }
  for t in $failed; do
    # The new test can't pass on the base.
    [ "$t" != "$new" ] || { echo "RESULT $t: FAULT OF THE CHANGE"; status=1; continue; }
    base=0 change=0
    git -C "$root" apply -R "$fix"
    run test $alone $yanked "$t" || base=$?
    git -C "$root" apply "$fix"
    run test $alone $yanked "$t" || change=$?
    case $base,$change in
      *,0) echo "RESULT $t: passes alone with the change (base exit $base), slow or flaky" ;;
      0,*) echo "RESULT $t: FAULT OF THE CHANGE, base passes, change exit $change"; status=1 ;;
      3,3) echo "RESULT $t: fails on the base too, not the change" ;;
      *) echo "RESULT $t: ERROR, base exit $base, change exit $change"; status=1 ;;
    esac
  done
  cd "$root"
}

# The change affects every go_test, so run all of them.
yanked=
check repository . -- //... -//docs:all
# Only compile examples without output, so they must still pass.
for t in //go/runfiles:runfiles_test //go/runfiles:example_test; do
  grep -qE "^$t +(\(cached\) +)?PASSED" "$RUNNER_TEMP/repository.log" &&
    echo "RESULT $t: passes with the change" ||
    { echo "RESULT $t: ERROR, not passed with the change"; status=1; }
done
yanked=--allow_yanked_versions=all
check tests-bcr tests/bcr $yanked //...
echo "RESULT exit $status"
exit $status
