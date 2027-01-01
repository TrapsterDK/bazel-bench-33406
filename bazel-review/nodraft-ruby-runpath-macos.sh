# //spec:runpath of #496 on macOS: the failure of CI, then the fix of the test. Linux must stay green.
source "$(dirname "$0")/nodraft/common.sh"
paths=(ruby-463 ruby-output-base-test ruby-output-base-fix)
start() { local ruby=$1; shift; use "$@"; cd examples/gem; echo "$ruby" >.ruby-version; }
versions=(3.3.12 3.4.11 4.0.7)
cached=$(ls -d "${RUNNER_TOOL_CACHE:-/none}"/Ruby/3.3.*/*/bin 2>/dev/null | tail -n 1) || true
if [[ -n $cached ]]; then export PATH="$cached:$PATH"; versions+=(system); ruby --version; else result system "NOT RUN, no Ruby 3.3 in the tool cache"; fi
runpath() { b test --nocache_test_results --test_output=errors //spec:runpath; }
for ruby in "${versions[@]}"; do
  start "$ruby" "${paths[@]}" ruby-runpath-test ruby-runpath-fix
  if [[ $RUNNER_OS == macOS ]]; then
    must_fail 'numbered\(1\) after unnumbered\(1\)' runpath
  else
    must_pass b test --nocache_test_results --test_output=errors //spec:runpath
  fi
  # The new test without the change of the install script.
  start "$ruby" "${paths[@]}" ruby-runpath-test ruby-runpath-macos
  must_fail 'still in the RUNPATH' runpath
  start "$ruby" "${paths[@]}" ruby-runpath-test ruby-runpath-fix ruby-runpath-macos
  must_pass b test --nocache_test_results --test_output=errors //spec:runpath
  must_pass b test --test_output=errors ...
  result "$ruby on $RUNNER_OS" "//spec:runpath and all tests of examples/gem pass"
done
