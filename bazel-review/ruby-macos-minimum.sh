source "$(dirname "$0")/ruby/common.sh"

minimums() {
  # Bazel prints the output of the install action to stdout.
  b build --macos_minimum_os=12.0 @bundle//:bundle >&2 || return
  find -L "$(b info output_path 2>/dev/null)" -path '*vendor/bundle*' -name '*.bundle' -exec otool -l {} + |
    awk '$1 == "minos" { print $2 }' | sort | uniq -c
}
only_12() {
  minimums >"$log.minimums" || return
  cat "$log.minimums"
  [[ "$(awk '{ print $2 }' "$log.minimums")" == 12.0 ]] || { echo "not only 12.0"; return 1; }
}

use macos-minimum-os.test
must_fail '_install_test .*FAILED' b test //ruby/tests/macos_minimum_os:all
if [[ $RUNNER_OS == macOS ]]; then
  cd examples/gem
  echo 4.0.7 >.ruby-version
  must_fail 'not only 12.0' only_12
  grep -E '^ *[0-9]+ [0-9.]+$' "$log"
  echo "RESULT macOS $(sw_vers -productVersion), SDK $(xcrun --show-sdk-version), minos without the change: $(awk '{ print $2 }' "$log.minimums" | xargs)"
  b clean
fi

use macos-minimum-os
must_pass b test --test_output=errors //ruby/tests/...
cd examples/gem
echo 4.0.7 >.ruby-version
if [[ $RUNNER_OS == macOS ]]; then must_pass only_12; fi
for ruby in 4.0.7 jruby-10.1.2.0; do
  echo "$ruby" >.ruby-version
  must_pass b test --macos_minimum_os=12.0 --nocache_test_results --test_output=errors ...
done
