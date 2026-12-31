source "$(dirname "$0")/b12-common.sh" perl

flags=(--test_output=errors)

use signal-exit-code empty-test-fails.test
must_fail "Failed test 'no tests'" b test "${flags[@]}" //test/entrypoint:empty_test_test

use signal-exit-code empty-test-fails
must_pass b test "${flags[@]}" //test/entrypoint:empty_test_test
must_fail 'printed no test results' b test "${flags[@]}" --test_env=SCRIPT='1;' //test/entrypoint:run_script
must_pass b test "${flags[@]}" //...
