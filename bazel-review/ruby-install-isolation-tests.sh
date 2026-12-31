source "$(dirname "$0")/ruby/common.sh"

# Prints the result of each test of examples/rails.
results() {
  cd "$root/examples/rails"
  echo 3.4.11 >.ruby-version
  b test --keep_going --nocache_test_results --test_output=errors //... >"$log" 2>&1 || true
  tail -n 60 "$log" >&2
  grep -E '^//.* (PASSED|FAILED|TIMEOUT|FLAKY|NO STATUS)' "$log" | awk '{print $1, $2}' | sort
}
# bazel_env fails here, and the CI of upstream does not notice: PowerShell does not run ./do_test.
bazel_env() { cd "$root/examples/rails"; b build //people_tracker:bazel_env; }

use
results >/tmp/base.results
must_fail 'x: function/utility not found' bazel_env
use windows-install-isolation
results >/tmp/fix.results
must_fail 'x: function/utility not found' bazel_env
sed 's/^/RESULT info: base: /' /tmp/base.results
sed 's/^/RESULT info: fix: /' /tmp/fix.results
grep -q PASSED /tmp/fix.results || { echo "WRONG: no test of examples/rails passed"; exit 1; }
must_pass diff /tmp/base.results /tmp/fix.results
