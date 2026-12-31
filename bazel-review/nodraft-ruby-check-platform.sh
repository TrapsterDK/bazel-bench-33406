# //spec:check_platform of #488: the failure of CI on TruffleRuby with the output of the script, then the fix.
source "$(dirname "$0")/nodraft/common.sh"
ruby=${ruby:-truffleruby-40.0.0}
spec=examples/gem/spec/check_platform_spec.rb
# The spec shows only true or false: also print what the script wrote and the options it got from Bundler.
show_output() {
  perl -pi -e 's/^(\s*)\[status\.success\?, output\]/$1warn "CHILD #{status.exitstatus} #{options} #{target} RUBYOPT=#{ENV["RUBYOPT"]}: #{output}"\n$&/' "$root/$spec"
  grep -q CHILD "$root/$spec" || { echo "WRONG: the spec was not changed"; exit 1; }
}
run() {
  use "$@"
  show_output
  cd examples/gem
  echo "$ruby" >.ruby-version
  status=0
  b test --nocache_test_results --test_output=all //spec:check_platform >"$log" 2>&1 || status=$?
  cat "$log"
  grep -qE 'out of [1-9][0-9]* tests?:' "$log" || { echo "WRONG: no tests ran"; exit 1; }
  grep -q '^CHILD ' "$log" || { echo "WRONG: the script did not run"; exit 1; }
  grep -qE '^4 examples, ' "$log" || { echo "WRONG: not 4 examples"; exit 1; }
  result "$ruby, ${*: -1}" "exit $status, $(grep -E '^4 examples, ' "$log")"
}
run ruby-488
if [[ $ruby == truffleruby* ]]; then
  [[ $status != 0 ]] || { echo "WRONG: the failure of CI did not happen"; exit 1; }
  grep -q 'got: \[false, false, false\]' "$log" || { echo "WRONG: other failure"; exit 1; }
fi
run ruby-488 ruby-488-fix
[[ $status == 0 ]] || { echo "WRONG: fails with the fix"; exit 1; }
# The unchanged spec.
use ruby-488 ruby-488-fix
cd examples/gem
echo "$ruby" >.ruby-version
must_pass b test --test_output=errors //spec:check_platform
