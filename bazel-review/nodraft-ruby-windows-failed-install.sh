# On Windows, a failed install must fail the action, also when no binstubs are made after it.
source "$(dirname "$0")/nodraft/common.sh"
parent=(ruby-463 ruby-output-base-test ruby-output-base-fix)
start() { use "$@"; cd examples/gem; echo 4.0.7 >.ruby-version; }
broken() {
  start "$@"
  sed -i 's/^    extra_args = \["--quiet"\],/    binstubs = False,\n    extra_args = ["--quiet", "--no-such-switch"],/' MODULE.bazel
  grep -q '"--no-such-switch"' MODULE.bazel
}
broken "${parent[@]}"
must_pass b build @bundle
grep -q 'Unknown switches' "$log" || { echo "WRONG: the install did not fail"; exit 1; }
broken "${parent[@]}" ruby-windows-logs-test ruby-windows-logs-fix
must_fail 'Unknown switches' b build @bundle
result "failed install with binstubs = False" "passes without the change and fails with it"
start "${parent[@]}" ruby-windows-logs-test
must_fail 'but the script with 0' b test --test_output=errors //:install_script_check_test
start "${parent[@]}" ruby-windows-logs-test ruby-windows-logs-fix
must_pass b test --test_output=errors //:reproducible_install_check_test //:install_script_check_test
result "install that works, with the change" "passes"
must_pass b test --test_output=errors ...
result "all tests of examples/gem" "passed"
