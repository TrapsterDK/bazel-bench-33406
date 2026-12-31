source "$(dirname "$0")/ruby/common.sh"

use windows-install-isolation
for ruby in 3.3.12 3.4.11 4.0.7; do
  cd "$root/examples/gem"
  echo "$ruby" >.ruby-version
  must_pass b build ...
  must_pass b test --nocache_test_results --test_output=errors ...
done
for example in deep_gem:3.3.12 rails:3.4.11; do
  cd "$root/examples/${example%:*}"
  echo "${example#*:}" >.ruby-version
  must_pass b test --nocache_test_results --test_output=errors //...
done
