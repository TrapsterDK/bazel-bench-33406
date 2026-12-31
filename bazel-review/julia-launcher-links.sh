set -euo pipefail
. ../bench/bazel-review/julia-test-then-fix.sh
target=//julia/private/tests/heap:fixed_heap_addresses_test
runs=20

# repeated <label>: runs the test $runs times, one at a time, and sets
# `mismatches` to the number of runs where the two probes printed different
# output. Any other failed check is an error.
repeated() {
  local code=0 logs log other
  run test --runs_per_test=$runs --local_test_jobs=1 --nocache_test_results --test_output=summary "$target" > repeated.log 2>&1 || code=$?
  tail -n 15 repeated.log
  rm repeated.log
  # 3: the build worked and a test failed.
  [ "$code" = 0 ] || [ "$code" = 3 ] || { echo "ERROR: exit code $code"; exit 1; }
  logs=$(bazel info --noannounce_rc bazel-testlogs 2>/dev/null)/julia/private/tests/heap/fixed_heap_addresses_test
  mismatches=0
  for i in $(seq $runs); do
    log=$logs/run_${i}_of_$runs/test.log
    other=$(grep "Expression: " "$log" | grep -v "Expression: out_a == out_b" || true)
    [ -z "$other" ] || { echo "ERROR: $1, run $i: $other"; exit 1; }
    if grep -q "Expression: out_a == out_b" "$log"; then
      mismatches=$((mismatches + 1))
      grep -A1 "Expression: out_a == out_b" "$log"
    elif grep -q "Some tests did not pass\|ERROR: " "$log"; then
      echo "ERROR: $1, run $i failed for another reason"
      tail -n 40 "$log"
      exit 1
    fi
  done
  echo "RESULT $1: the probes differ in $mismatches of $runs runs"
}

nproc
repeated "unchanged base"
base=$mismatches

git apply "$patches/julia-launcher-links-test.patch"
code=0
run test --test_output=errors "$target" > base.log 2>&1 || code=$?
[ "$code" = 3 ] || { tail -n 60 base.log; echo "ERROR: exit code $code without the fix, not 3"; exit 1; }
grep -q 'linked == "true"' base.log || { tail -n 60 base.log; echo "ERROR: failed for another reason"; exit 1; }
rm base.log
echo "OK: the libraries are not linked without the fix"

git apply "$patches/julia-launcher-links-fix.patch"
repeated "with the fix"
echo "OK: the libraries are linked with the fix"
if [ "$mismatches" -gt 0 ] && [ "$base" = 0 ]; then
  echo "ERROR: the probes differ only with the fix"
  exit 1
fi

# Retry this one test only if it also fails now and then on the base.
retry=""
[ "$base" = 0 ] || retry="--flaky_test_attempts=$target@5"
run test --test_output=errors $retry //...
run test --test_output=errors $retry --//julia/settings:version=1.10.10 //julia/private/tests/...
