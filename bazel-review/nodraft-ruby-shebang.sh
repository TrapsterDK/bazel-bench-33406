# The scripts of an installed gem must not name the path of Ruby.
source "$(dirname "$0")/nodraft/common.sh"
start() { use "$@"; cd examples/gem; echo "$ruby" >.ruby-version; }
rubies=(4.0.7 jruby-10.1.2.0)
# There is no TruffleRuby for Windows.
[[ $RUNNER_OS == Windows ]] || rubies+=(truffleruby-40.0.0)
for ruby in "${rubies[@]}"; do
  start ruby-shebang-test
  must_fail 'starts with an absolute path to Ruby' b test --test_output=errors //:gem_install_check_test
  result "$ruby without the change, first line for Ruby" "$(grep -m 1 -E '^#!.*ruby' "$log")"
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
