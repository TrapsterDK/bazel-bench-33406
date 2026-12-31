# The profiler runtime change for MSVC leaves the cc_info tests on Linux as they were.
name=rules-rust-profiler-hb
source "$(dirname "${BASH_SOURCE[0]}")/rules-rust-common.sh"

apply test
must_pass "cc_info tests without the fix" test --keep_going --test_output=errors //test/unit/cc_info/...
apply fix
must_pass "cc_info tests with the fix" test --keep_going --test_output=errors //test/unit/cc_info/...
finish
