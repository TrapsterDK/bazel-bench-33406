# On top of #463 and ruby-output-base: the logs of a bundle on Windows, and what still differs without them.
source "$(dirname "$0")/nodraft/common.sh"
parent=(ruby-463 ruby-output-base-test ruby-output-base-fix)
start() { use "$@"; cd examples/gem; echo "$ruby" >.ruby-version; }
for ruby in 4.0.7 jruby-10.1.2.0; do
  if [[ $ruby != jruby* ]]; then
    start "${parent[@]}" ruby-windows-logs-test
    must_fail 'build files were left' b test --test_output=errors //:reproducible_install_check_test
    start "${parent[@]}"
    compare "$ruby without the change" @bundle 'vendor/bundle$'
  fi
  start "${parent[@]}" ruby-windows-logs-test ruby-windows-logs-fix
  must_pass b test --test_output=errors //:reproducible_install_check_test
  compare "$ruby with the change" @bundle 'vendor/bundle$'
  must_pass b test --test_output=errors ...
  result "$ruby, all tests of examples/gem" "passed"
done
