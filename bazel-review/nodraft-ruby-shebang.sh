# The scripts of an installed gem must not name the output base.
source "$(dirname "$0")/nodraft/common.sh"
start() { use "$@"; cd examples/gem; echo "$ruby" >.ruby-version; }
for ruby in 4.0.7 jruby-10.1.2.0; do
  start ruby-shebang-test
  must_fail 'names a path of the output base' b test --test_output=errors //:gem_install_check_test
  compare "$ruby without the change" @bundle//:bundler-2.6.9 'bundler-2\.6\.9$'
  (( differ > 0 )) || { echo "WRONG: no difference without the change"; exit 1; }
  start ruby-shebang-test ruby-shebang-fix
  must_pass b test --test_output=errors //:gem_install_check_test
  compare "$ruby with the change" @bundle//:bundler-2.6.9 'bundler-2\.6\.9$'
  (( differ == 0 )) || { echo "WRONG: files still differ"; exit 1; }
  must_pass b test --test_output=errors ...
  result "$ruby, all tests of examples/gem" "passed"
done
if [[ $RUNNER_OS == Linux ]]; then
  use ruby-shebang-test ruby-shebang-fix
  must_pass b run :buildifier.check
  result "buildifier" "passed"
fi
