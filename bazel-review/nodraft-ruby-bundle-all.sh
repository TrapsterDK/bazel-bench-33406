# All bundle changes together on Linux.
source "$(dirname "$0")/nodraft/common.sh"
all=(ruby-463 ruby-output-base-test ruby-output-base-fix ruby-runpath-test ruby-runpath-fix ruby-windows-logs-test ruby-windows-logs-fix)
use "${all[@]}"
cd examples/gem
echo 4.0.7 >.ruby-version
must_pass b test --test_output=errors //:reproducible_install_check_test //:install_script_check_test //spec:native_extension //spec:runpath
compare "4.0.7 with all changes" @bundle 'vendor/bundle$'
(( differ == 0 )) || { echo "WRONG: files still differ"; exit 1; }
must_pass b test --test_output=errors ...
result "all tests of examples/gem" "passed"
use "${all[@]}"
must_pass b run :buildifier.check
must_pass b test --ignore_dev_dependency --test_output=errors //ruby/tests:all
result "buildifier and //ruby/tests" "passed"
