# On top of #463 and ruby-output-base: the logs of a bundle on Windows, and what still differs without them.
source "$(dirname "$0")/nodraft/common.sh"
parent=(ruby-463 ruby-output-base-test ruby-output-base-fix)
start() { use "$@"; cd examples/gem; echo "$ruby" >.ruby-version; }
for ruby in 4.0.7 jruby-10.1.2.0; do
  if [[ $ruby != jruby* ]]; then
    start "${parent[@]}" ruby-windows-logs-test
    must_fail 'build files were left' b test --test_output=errors //:reproducible_install_check_test
  fi
  start "${parent[@]}"
  compare "$ruby without the change" @bundle 'vendor/bundle$'
  without=$differ
  start "${parent[@]}" ruby-windows-logs-test ruby-windows-logs-fix
  must_pass b test --test_output=errors //:reproducible_install_check_test
  compare "$ruby with the change" @bundle 'vendor/bundle$'
  if [[ $ruby == jruby* ]]; then
    # JRuby builds no native extensions, so it may have no logs to delete.
    (( differ <= without )) || { echo "WRONG: $differ files differ, $without without the change"; exit 1; }
  else
    (( differ < without )) || { echo "WRONG: no gain, $differ files differ, $without without the change"; exit 1; }
  fi
  result "$ruby, files that differ" "$without without the change, $differ with it"
  must_pass b test --test_output=errors ...
  result "$ruby, all tests of examples/gem" "passed"
done

# A failed install must fail the action, also when no binstubs are made after it.
broken() {
  start "$@"
  sed -i 's/^    extra_args = \["--quiet"\],/    binstubs = False,\n    extra_args = ["--quiet", "--no-such-switch"],/' MODULE.bazel
  grep -q '"--no-such-switch"' MODULE.bazel
}
ruby=4.0.7
broken "${parent[@]}"
must_fail 'Unknown switches' b build @bundle
broken "${parent[@]}" ruby-windows-logs-test ruby-windows-logs-fix
must_fail 'Unknown switches' b build @bundle
template=$root/ruby/private/bundle_install/bundle_install.cmd.tpl
sed -i '/^if %ERRORLEVEL% NEQ 0 exit/d' "$template"
! grep -q 'NEQ 0' "$template" || { echo "WRONG: the check is still there"; exit 1; }
must_pass b build @bundle
result "failed install with binstubs = False" "fails without and with the change, and passes when the change has no exit check"
