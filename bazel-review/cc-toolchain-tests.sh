# The covering tests of both rules_cc branches, and the tokenizer test on base: it describes
# existing behaviour, so it must pass there too.
. "$(dirname "$0")/held16-common.sh"
export USE_BAZEL_VERSION=9.4.0
tests="//tests/rule_based_toolchain/... //tests/cc/common/... -//tests/rule_based_toolchain/tool_map:_duplicate_action_test_subject"
git apply "$bench/cc-plain-string-test.patch"
must_pass "base with the tokenizer test" test --test_output=errors -- $tests
git apply "$bench/cc-plain-string-fix.patch"
must_pass "plain strings" test --test_output=errors -- $tests
git apply -R "$bench/cc-plain-string-fix.patch"
git apply "$bench/cc-args-once.patch"
must_pass "args once" test --test_output=errors -- $tests
exit "$status"
