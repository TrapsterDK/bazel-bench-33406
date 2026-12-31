source "$(dirname "$0")/ruby/common.sh"

for patch in windows-launcher-runfiles cross-platform-ruby-file split-coverage-postprocessing native-gem-platform macos-minimum-os; do
  use "$patch"
  must_pass b run :buildifier.check
  must_pass b test --test_output=errors ...
  must_pass b test --ignore_dev_dependency --test_output=errors //ruby/tests:all
done
