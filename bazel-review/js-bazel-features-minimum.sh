# A link in the package store that Bazel 8.9.0 creates on Windows before its target exists.
source "$(dirname "$0")/b12-common.sh" js

flags=(--nocache_test_results --test_output=errors)
if [[ $RUNNER_OS == Windows ]]; then flags+=(--enable_runfiles --build_runfile_links); fi

# Cleans first: a link that is made again after its target exists always gets the right type.
one_test() {
  b clean
  b "$1" "${flags[@]}" //:first_party_jslib_test && grep -q 'Executed 1 out of 1 test' "$log"
}

all_tests() {
  b clean
  b test "${flags[@]}" //...
}

summary() {
  local status=0
  all_tests >"$log" 2>&1 || status=$?
  grep -E '(PASSED|FAILED|TIMEOUT|NO STATUS)|^Executed|^ERROR' "$log" || true
  grep -qE '^Executed [1-9]' "$log" || { tail -n 80 "$log"; echo 'WRONG: no test ran'; exit 1; }
  echo "RESULT $1, e2e/bzlmod //...: exit $status"
  return $status
}

if [[ $RUNNER_OS == Windows ]]; then
  export USE_BAZEL_VERSION=8.9.0
  use
  cd e2e/coverage
  must_fail "Cannot find module '@repro/jslib'" one_test test
  must_fail "Cannot find module '@repro/jslib'" one_test coverage
  echo 'RESULT base: module not found under test and coverage'
  use bazel-features-minimum
  cd e2e/coverage
  must_pass one_test test
  must_pass one_test coverage
  echo 'RESULT with the change: module found under test and coverage'

  use
  cd e2e/bzlmod
  base=0
  summary base || base=$?
  use bazel-features-minimum
  cd e2e/bzlmod
  if ! summary 'with the change'; then
    tail -n 80 "$log"
    if [[ $base == 0 ]]; then echo 'WRONG: failed only with the change'; exit 1; fi
  fi
else
  use bazel-features-minimum
  for version in 7.7.1 8.9.0 9.4.0; do
    export USE_BAZEL_VERSION=$version
    cd "$root/e2e/bzlmod"
    summary "Bazel $version" || { tail -n 80 "$log"; exit 1; }
    cd "$root/e2e/coverage"
    must_pass one_test test
  done
fi
echo 'RESULT: done'
