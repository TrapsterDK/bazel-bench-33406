# //spec:runpath of #496 with --target-rbconfig: fails without the change, passes with it.
source "$(dirname "$0")/nodraft/common.sh"
head=(ruby-463 ruby-output-base-test ruby-output-base-fix ruby-496-head)
start() { local ruby=$1; shift; use "$@"; cd examples/gem; echo "$ruby" >.ruby-version; }
for ruby in 3.3.12 3.4.11 4.0.7; do
  if [[ $ruby != 3.3.* ]]; then
    start "$ruby" "${head[@]}" ruby-target-rbconfig-test
    must_fail 'a target lib directory with another shared library is gone' b test --nocache_test_results --test_output=errors //spec:runpath
  fi
  start "$ruby" "${head[@]}" ruby-target-rbconfig-test ruby-target-rbconfig-fix
  must_pass b test --nocache_test_results --test_output=errors //spec:runpath
  must_pass b test --test_output=errors ...
  result "$ruby on $RUNNER_OS" "//spec:runpath and all tests of examples/gem pass"
done
