set -eu
. ../bench/bazel-review/test-then-fix.sh
failed=0
alone() {
  for t in //go/tools/builders:stdliblist_test //tests/core/cross:proto_test; do
    run build "$t"
    if run test "$t" --nocache_test_results --runs_per_test=3 --local_test_jobs=1 --test_timeout=1800 --test_output=errors --test_summary=detailed > alone.log 2>&1; then
      echo "RESULT $1 passes $t"
    else
      echo "RESULT $1 FAILS $t"
      failed=1
    fi
    grep -E '^//.*(PASSED|FAILED|TIMEOUT)|Stats over' alone.log | sed "s/^/RESULT $1 /" || true
    [ "$failed" = 0 ] || tail -n 80 alone.log
    rm alone.log
  done
}
alone base
git apply "$patches/rules-go-sdk-repos-test.patch"
git apply "$patches/rules-go-sdk-repos-fix.patch"
alone change
exit "$failed"
