# On aspect-build/rules_jest#389: the Jest report must be in COVERAGE_DIR without split post-processing too.
source "$(dirname "$0")/held-issues-common.sh" jest

report=bazel-testlogs/cov_jest_bazel_merger/coverage.dat
cover() {
  must_pass b coverage --instrument_test_targets --nocache_test_results --test_output=errors //:cov_jest_bazel_merger
  cat "$report"
}

use coverage-dir.test
cd e2e/coverage
cover
grep -qx 'SF:bar.js' "$report" || { echo "WRONG: no report of the child"; exit 1; }
if grep -qx 'SF:foo.js' "$report"; then echo "WRONG: the base keeps the Jest report"; exit 1; fi
echo "RESULT: the base loses the Jest report, only bar.js is left"
must_fail 'FAIL \[cov_jest_bazel_merger\]' ./test.sh
echo "RESULT: test.sh fails without the fix"

use coverage-dir.test coverage-dir
cd e2e/coverage
cover
grep -qx 'SF:bar.js' "$report" && grep -qx 'SF:foo.js' "$report" || { echo "WRONG: a report is missing"; exit 1; }
must_pass ./test.sh
echo "RESULT: test.sh passes with the fix, inline and split"
cd "$root"
must_pass b test --test_output=errors //...
echo "RESULT: the tests of rules_jest pass with the fix"
