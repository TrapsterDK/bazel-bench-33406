source "$(dirname "$0")/b12-common.sh" jest

flags=(--instrument_test_targets --nocache_test_results --test_output=errors)
if [[ $RUNNER_OS == Windows ]]; then
  # Bazel cannot start a test with coverage on Windows before 8.5.0 (bazelbuild/bazel#26927).
  export USE_BAZEL_VERSION=8.9.0
  # rules_jest updates the lockfile for Bazel 8 in its CI too.
  flags+=(--enable_runfiles --lockfile_mode=update)
fi

executed() {
  tr -d '\r' <"bazel-testlogs/$1/coverage.dat" >report.txt
  cat report.txt
  grep -qx "FNDA:1,$2" report.txt || { echo "$2() not reported as executed"; return 1; }
}

use coverage-alias-imports.test
cd e2e/coverage
must_fail 'same module' b coverage "${flags[@]}" //:cov_jest_alias
must_pass b coverage "${flags[@]}" //:cov_jest_linked
must_fail 'linked\(\) not reported' executed cov_jest_linked linked

use coverage-alias-imports
cd e2e/coverage
must_pass b coverage "${flags[@]}" //:cov_jest_alias //:cov_jest_linked
must_pass executed cov_jest_alias foobar
must_pass executed cov_jest_linked linked

if [[ $RUNNER_OS != Windows ]]; then
  must_pass ./test.sh
  cd ../smoke_jest_29
  must_pass ./test.sh
  cd "$root"
  must_pass b test --test_output=errors //...
fi
