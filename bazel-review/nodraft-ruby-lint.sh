# buildifier and the Starlark tests with both bundle changes.
source "$(dirname "$0")/nodraft/common.sh"
use ruby-463 ruby-output-base-test ruby-output-base-fix ruby-windows-logs-test ruby-windows-logs-fix
must_pass b run :buildifier.check
must_pass b test --ignore_dev_dependency --test_output=errors //ruby/tests:all
result "buildifier and //ruby/tests" "passed"
