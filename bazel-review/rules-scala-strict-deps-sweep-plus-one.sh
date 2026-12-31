# Strict deps with the ast method: the tests with the plus-one toolchain, and scaladoc.
set -euo pipefail
change=rules-scala-strict-deps
. ../bench/bazel-review/rules-scala-part.sh
. ../bench/bazel-review/rules-scala-sweep.sh
apply_change
sweep //test_expect_failure/plus_one_deps:plus_one_deps
run test --keep_going --test_output=errors --jobs=4 --worker_max_instances=2 --local_resources=nested_bazel=1 //test/scaladoc/... | tee scaladoc.log
count=$(grep -Ec '^//.* PASSED' scaladoc.log || true)
[ "$count" -gt 0 ] || { echo "ERROR: no scaladoc tests ran"; exit 1; }
echo "RESULT $change, scaladoc: passed ($count targets)"
