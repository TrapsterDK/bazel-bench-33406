# A module that calls go_repository without a bazel_dep on package_metadata and rules_license.
set -eu
patches=$PWD/../bench/bazel-review
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
logs=$(mktemp -d)
git apply "$patches/gazelle-package-info-labels-test.patch"

# The pinned 9.0.0rc1 can crash while it writes the lock file.
test_dep() {
  code=0
  (cd tests/bcr/go_mod && USE_BAZEL_VERSION=$1 bazel test $opts --test_output=all --test_arg=-test.v @test_dep//:test) > "$logs/test_dep.log" 2>&1 || code=$?
  tail -n 40 "$logs/test_dep.log"
}

for version in 7.7.3 8.9.0 9.4.0; do
  test_dep $version
  [ "$code" != 0 ] || { echo "ERROR: passes without the fix"; exit 1; }
  grep -Eq "No repository visible as '@(package_metadata|rules_license)'" "$logs/test_dep.log" || { echo "ERROR: failed for another reason"; exit 1; }
  echo "RESULT base, Bazel $version: fails, $(grep -Eom1 "No repository visible as '@[a-z_]*'" "$logs/test_dep.log")"
done

git apply "$patches/gazelle-package-info-labels-fix.patch"
for version in 7.7.3 8.9.0 9.4.0; do
  test_dep $version
  [ "$code" = 0 ] && grep -q -- "--- PASS: TestGoRepository" "$logs/test_dep.log" || { echo "ERROR: TestGoRepository does not pass"; exit 1; }
  echo "RESULT fix, Bazel $version: TestGoRepository passes"
done
output_base=$(cd tests/bcr/go_mod && USE_BAZEL_VERSION=9.4.0 bazel info $opts output_base 2> /dev/null)
grep -h "^load" "$output_base"/external/*com_github_pkg_errors/_gazelle_generated/BUILD.bazel || true

covering() {
  local name=$1 expected=$2
  shift 2
  "$@" > "$logs/cover.log" 2>&1 || { tail -n 150 "$logs/cover.log"; echo "ERROR: $name fails"; exit 1; }
  tail -n 30 "$logs/cover.log"
  grep -Eq "^$expected +.*PASSED" "$logs/cover.log" || { echo "ERROR: $expected did not run"; exit 1; }
  echo "RESULT fix: $name passed, $(grep -Ec '^(@.*)?//.* PASSED' "$logs/cover.log") targets"
}
cd tests/bcr/go_mod
covering tests/bcr/go_mod //pkg:pkg_test env USE_BAZEL_VERSION=9.4.0 bazel test $opts --test_output=errors //... @test_dep//...
cd ../go_work
covering tests/bcr/go_work "@.*test_dep//.*" env USE_BAZEL_VERSION=9.4.0 bazel test $opts --test_output=errors //... @test_dep//...
cd ../../..
covering "WORKSPACE mode" //internal:bazel_test bazel test $opts --noenable_bzlmod --enable_workspace --test_output=errors //internal:bazel_test
covering "Bzlmod mode" "//tests/bzlmod:.*" bazel test $opts --test_output=errors //tests/bzlmod/... //internal/bzlmod/...
