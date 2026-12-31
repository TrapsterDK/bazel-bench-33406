# On top of #463: a bundle must not depend on the output base.
source "$(dirname "$0")/nodraft/common.sh"
ruby=${ruby:-4.0.7}
start() { use "$@"; cd examples/gem; echo "$ruby" >.ruby-version; }
tested=(ruby-463 ruby-output-base-test)
paths=("${tested[@]}" ruby-output-base-fix)
runpath=("${paths[@]}" ruby-runpath-test ruby-runpath-fix)
script="$root/ruby/private/bundle_install.bzl"
# Changes the script without its part $1, to see that the check of that part fails by itself.
without() {
  cp "$script" "$log.bzl"
  perl -pi -e "$1" "$script"
  ! cmp -s "$script" "$log.bzl" || { echo "WRONG: nothing changed"; exit 1; }
}

start "${tested[@]}"
must_fail 'build files were left' b test --test_output=errors //:reproducible_install_check_test
must_fail 'does not name /ruby/include' b test --test_output=errors //spec:native_extension
must_fail 'is gone after a failed install' b test --test_output=errors //:install_script_check_test
start ruby-463
compare "$ruby with #463" @bundle 'vendor/bundle$'
(( differ > 0 )) || { echo "WRONG: no difference without the change"; exit 1; }

start "${paths[@]}"
without 's/^    config\[name\] = .*//'
must_fail 'does not name /proc/self/cwd' b test --test_output=errors //spec:native_extension
if [[ $RUNNER_OS == macOS ]]; then
  start "${paths[@]}"
  without 's/ -Wl,-S//'
  must_fail 'has a debug map' b test --test_output=errors //spec:native_extension
fi
start "${paths[@]}"
must_pass b test --test_output=errors //:reproducible_install_check_test //:install_script_check_test //spec:native_extension
compare "$ruby with the path change only" @bundle 'vendor/bundle$'
if [[ $RUNNER_OS == Linux ]]; then
  (( differ > 0 )) || { echo "WRONG: nothing differs without the RUNPATH change"; exit 1; }
  if grep -vE '^Files .*\.so and .*\.so differ$' "$log"; then echo "WRONG: other files than extensions differ"; exit 1; fi
  result "$ruby with the path change only" "all $differ different files are .so files"
fi
# Ruby has no RPATHFLAG on macOS, so the RUNPATH commit is not needed there.
[[ $RUNNER_OS != macOS ]] || (( differ == 0 )) || { echo "WRONG: files still differ"; exit 1; }

start "${paths[@]}" ruby-runpath-test
must_fail 'still in the RUNPATH' b test --test_output=errors //spec:runpath
[[ $RUNNER_OS != Linux ]] || must_fail 'names a path of the build' b test --test_output=errors //:reproducible_install_check_test
start "${runpath[@]}"
compare "$ruby with both changes" @bundle 'vendor/bundle$'
(( differ == 0 )) || { echo "WRONG: files still differ"; exit 1; }
must_pass b test --test_output=errors ...
result "$ruby, all tests of examples/gem" "passed"
must_pass b coverage //spec:add //spec:plain
grep -q 'SF:.*lib/gem/add.rb' bazel-testlogs/spec/add/coverage.dat || { echo "WRONG: no coverage of add.rb"; exit 1; }
result "$ruby, coverage" "has lib/gem/add.rb"
if [[ $RUNNER_OS == Linux ]]; then
  use "${runpath[@]}"
  must_pass b run :buildifier.check
  must_pass b test --ignore_dev_dependency --test_output=errors //ruby/tests:all
  result "buildifier and //ruby/tests" "passed"
fi
