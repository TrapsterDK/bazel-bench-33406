# On top of #463: the extensions of a bundle must not depend on the output base.
source "$(dirname "$0")/nodraft/common.sh"
ruby=${ruby:-4.0.7}
start() { use "$@"; cd examples/gem; echo "$ruby" >.ruby-version; }
if [[ $ruby == system ]]; then
  bin=$(ls -d "$RUNNER_TOOL_CACHE"/Ruby/3.3.*/*/bin | tail -n 1)
  export PATH="$bin:$PATH"
  ruby --version
fi
if [[ $ruby != jruby* && $ruby != system ]]; then
  start ruby-463 ruby-output-base-test
  must_fail 'build files were left' b test --test_output=errors //:reproducible_install_check_test
  # The test does nothing with TruffleRuby.
  [[ $ruby == truffleruby* ]] || must_fail 'still in the RUNPATH|ZERO_AR_DATE is not set' b test --test_output=errors //spec:native_extension
  must_fail 'is gone after a failed install' b test --test_output=errors //:install_script_check_test
  start ruby-463
  compare "$ruby with #463" @bundle 'vendor/bundle$'
  (( differ > 0 )) || { echo "WRONG: no difference without the change"; exit 1; }
  # The change without one part, so that the check of that part fails by itself.
fi
if [[ $ruby == [0-9]* ]]; then
  start ruby-463 ruby-output-base-test ruby-output-base-fix
  if [[ $RUNNER_OS == Linux ]]; then
    sed -i 's/def create_makefile(/def not_create_makefile(/' "$root/ruby/private/bundle_install.bzl"
    grep -q 'def not_create_makefile(' "$root/ruby/private/bundle_install.bzl"
    must_fail 'names a path of the build' b test --test_output=errors //:reproducible_install_check_test
    must_fail 'still in the RUNPATH' b test --test_output=errors //spec:native_extension
  else
    sed -i '/ENV."ZERO_AR_DATE"/d' "$root/ruby/private/bundle_install.bzl"
    must_fail 'ZERO_AR_DATE is not set' b test --test_output=errors //spec:native_extension
  fi
fi
start ruby-463 ruby-output-base-test ruby-output-base-fix
must_pass b test --test_output=errors //:reproducible_install_check_test //:install_script_check_test //spec:native_extension
compare "$ruby with #463 and the change" @bundle 'vendor/bundle$'
(( differ == 0 )) || { echo "WRONG: files still differ"; exit 1; }
must_pass b test --test_output=errors ...
result "$ruby, all tests of examples/gem" "passed"
must_pass b coverage //spec:add //spec:plain
grep -q 'SF:.*lib/gem/add.rb' bazel-testlogs/spec/add/coverage.dat || { echo "WRONG: no coverage of add.rb"; exit 1; }
result "$ruby, coverage" "has lib/gem/add.rb"
if [[ $RUNNER_OS == Linux && $ruby == 4.0.7 ]]; then
  use ruby-463 ruby-output-base-test ruby-output-base-fix
  must_pass b run :buildifier.check
  must_pass b test --ignore_dev_dependency --test_output=errors //ruby/tests:all
  result "buildifier and //ruby/tests" "passed"
fi
