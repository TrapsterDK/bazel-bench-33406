# TestNoCgo must fail without `pure`, and the whole target must pass with it.
. "$(dirname "$0")/held16-common.sh"
target=//tests/integration/go_bin_runner:go_bin_runner_test
git apply "$bench/go-bin-runner-pure-test.patch"
must_fail "without pure" 3 "expected the standard library of //go to be built without cgo" test --test_output=errors "$target"
git apply "$bench/go-bin-runner-pure-fix.patch"
must_pass "with pure" test --test_output=errors "$target"
must_pass "bazel run //go" run //go -- version
exit "$status"
