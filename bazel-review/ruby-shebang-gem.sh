# The scripts of an installed gem must not name the path of Ruby. `bundle lock` runs first, as in the CI
# of rules_ruby: it can change the Bundler version in Gemfile.lock to the one of the Ruby.
source "$(dirname "$0")/nodraft/common.sh"
start() {
  use "$@"
  cd examples/gem
  echo "$ruby" >.ruby-version
  must_pass b run @ruby//:bundle -- lock
  bundler=$(tail -n 1 Gemfile.lock | tr -d ' \r')
  echo "$ruby, Bundler in Gemfile.lock: $bundler"
}
rubies=(3.3.12 3.4.11 4.0.7 jruby-10.1.2.0)
# There is no TruffleRuby for Windows.
[[ $RUNNER_OS == Windows ]] || rubies+=(truffleruby-40.0.0)
check() {
  start ruby-shebang-gem-test
  # The label that the first version of the test used.
  if [[ $bundler != 2.6.9 ]]; then
    must_fail "no such target .*bundler-2\.6\.9" b build @bundle//:bundler-2.6.9
  fi
  must_fail 'starts with an absolute path to Ruby' b test --test_output=errors //executable:shebang_test
  echo "$ruby without the change: $(grep -m 1 -E '^#!.*ruby' "$log")"
  start ruby-shebang-gem-test ruby-shebang-gem-fix
  must_pass b test --test_output=all //executable:shebang_test
  must_pass b build ...
  must_pass b test --test_output=errors ...
}
red=0
for ruby in "${rubies[@]}"; do
  # Not `check || ...`: that would turn off `set -e` inside.
  set +e
  (set -e; check)
  code=$?
  set -e
  if (( code == 0 )); then
    result "Ruby $ruby" "passed, fails without the change"
  else
    result "Ruby $ruby" "FAILED"
    red=1
  fi
done
if [[ $RUNNER_OS == Linux ]]; then
  use ruby-shebang-gem-test ruby-shebang-gem-fix
  must_pass b run :buildifier.check
  result "buildifier" "passed"
fi
(( red == 0 )) || { echo "WRONG: a Ruby failed"; exit 1; }
