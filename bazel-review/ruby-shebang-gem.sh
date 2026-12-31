# The scripts of an installed gem must not name the path of Ruby. `bundle lock` runs first, as in the CI
# of rules_ruby: it changes the Bundler version in Gemfile.lock to the one of each Ruby.
source "$(dirname "$0")/nodraft/common.sh"
start() {
  use "$@"
  cd examples/gem
  echo "$ruby" >.ruby-version
  must_pass b run @ruby//:bundle -- lock
  result "$ruby, Bundler in Gemfile.lock" "$(tail -n 1 Gemfile.lock | tr -d ' \r')"
}
rubies=(3.3.12 3.4.11 4.0.7 jruby-10.1.2.0)
# There is no TruffleRuby for Windows.
[[ $RUNNER_OS == Windows ]] || rubies+=(truffleruby-40.0.0)
for ruby in "${rubies[@]}"; do
  start ruby-shebang-gem-test
  if [[ $ruby == 3.3.12 ]]; then
    must_fail "no such target .*bundler-2\.6\.9" b build @bundle//:bundler-2.6.9
  fi
  must_fail 'starts with an absolute path to Ruby' b test --test_output=errors //executable:shebang_test
  result "$ruby without the change, line for Ruby" "$(grep -m 1 -E '^#!.*ruby' "$log")"
  start ruby-shebang-gem-test ruby-shebang-gem-fix
  must_pass b test --test_output=all //executable:shebang_test
  must_pass b build ...
  must_pass b test --test_output=errors ...
  result "$ruby, all tests of examples/gem" "passed"
done
if [[ $RUNNER_OS == Linux ]]; then
  use ruby-shebang-gem-test ruby-shebang-gem-fix
  must_pass b run :buildifier.check
  result "buildifier" "passed"
fi
