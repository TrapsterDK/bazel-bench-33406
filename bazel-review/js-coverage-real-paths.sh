source "$(dirname "$0")/b12-common.sh" js

flags=(--nocache_test_results --test_output=errors)
if [[ $RUNNER_OS == Windows ]]; then
  # Bazel cannot start a test with coverage on Windows before 8.5.0 (bazelbuild/bazel#26927).
  export USE_BAZEL_VERSION=8.9.0
  flags+=(--enable_runfiles)
else
  # Always off on Windows.
  flags+=(--test_env=JS_BINARY__PATCH_NODE_FS=0)
fi

report() {
  tr -d '\r' <bazel-testlogs/test/coverage.dat >"$log.report"
  cat "$log.report"
  grep -qx 'FNDA:1,covered' "$log.report" || { echo "covered() not reported as executed"; return 1; }
}

# The assertion of the base pipes echo into grep -q under pipefail, so it fails at random when
# grep exits before echo has written all lines.
without_sigpipe() {
  local file=$root/js/private/test/coverage/BUILD.bazel
  sed -i.bak 's/echo "$record" | grep -qxF "$expected" ||/grep -qxF "$expected" <<<"$record" ||/' "$file"
  grep -qF '<<<"$record"' "$file"
}

unit_tests() {
  b coverage --nocache_test_results --test_output=errors "$@"
}

if [[ $RUNNER_OS != Windows ]]; then
  use coverage-real-paths.test
  without_sigpipe
  must_fail "expected 'FN:1,transpiledCovered'" unit_tests //js/private/test/coverage:real_path
fi

use coverage-real-paths.test
cd e2e/coverage
must_pass b coverage "${flags[@]}" //:test
must_fail 'covered\(\) not reported' report

use coverage-real-paths
cd e2e/coverage
must_pass b coverage "${flags[@]}" //:test //:first_party_jslib_test
must_pass report

if [[ $RUNNER_OS != Windows ]]; then
  cd "$root"
  without_sigpipe
  must_pass unit_tests //js/private/test/coverage/... //js/private/coverage:all
  must_pass unit_tests --experimental_split_coverage_postprocessing --experimental_fetch_all_coverage_outputs //js/private/test/coverage/...
  cd e2e/coverage
  must_pass ./test.sh
fi
