source "$(dirname "$0")/ruby/common.sh"

# examples/rails can't run on Windows: its Gemfile.lock files list no Windows platform.
use windows-install-isolation
for ruby in 3.3.12 3.4.11 4.0.7; do
  cd "$root/examples/gem"
  echo "$ruby" >.ruby-version
  must_pass b build ...
  must_pass b test --nocache_test_results --test_output=errors ...
done
cd "$root/examples/deep_gem"
echo 3.3.12 >.ruby-version
must_pass b test --nocache_test_results --test_output=errors //...
