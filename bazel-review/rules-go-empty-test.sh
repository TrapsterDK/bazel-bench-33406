# go_test fails if there is nothing to run.
# Every test that fails with the change runs again alone, on the base and then
# with the change. Only one that passes on the base and fails with the change
# makes the row red.
set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
fix=$patches/rules-go-empty-test-fix.patch
new=//tests/core/go_test:empty_test
if [ "${RUNNER_OS:-}" = Windows ]; then
  # The setup of .bazelci/presubmit.yml: Go needs mingw for cgo.
  /c/msys64/usr/bin/pacman.exe -S --noconfirm --needed mingw-w64-x86_64-gcc
  export PATH="/c/msys64/mingw64/bin:$PATH"
  path='C:/msys64/usr/bin;C:/msys64/bin;C:/msys64/mingw64/bin;C:/Windows/system32;C:/Windows;C:/Windows/System32/Wbem'
  cat > "$RUNNER_TEMP/windows.bazelrc" <<EOF
build "--action_env=PATH=$path"
test --test_env=LOCALAPPDATA
test --test_env=PATH
test --test_env=BAZEL_SH
test "--test_env=GO_BAZEL_TEST_BAZELFLAGS=--cpu=x64_windows --compiler=mingw-gcc --extra_toolchains=@local_config_cc//:cc-toolchain-x64_windows_mingw --action_env=PATH --host_platform=@@rules_go+//go/toolchain:windows_amd64_cgo --cxxopt=-std=c++17 --host_cxxopt=-std=c++17"
EOF
  startup="$startup --bazelrc=$(cygpath -m "$RUNNER_TEMP/windows.bazelrc")"
fi
fails_then_passes rules-go-empty-test $new "expected bazel test to fail with exit code 3"
echo "RESULT $new: fails on the base, passes with the change"

root=$PWD
status=0
alone="--nocache_test_results --local_test_jobs=1 --test_output=errors"

# check <name> <directory> <bazel test arguments>: runs the tests with the change.
check() {
  local name=$1 dir=$2 log=$RUNNER_TEMP/$1.log code=0 passed failed t base change
  shift 2
  cd "$dir"
  run test --keep_going --test_output=errors "$@" 2>&1 | tee "$log" || code=$?
  passed=$(grep -cE '^(//|@)[^ ]+ +(\(cached\) +)?PASSED' "$log" || true)
  failed=$(sed -nE 's/^((\/\/|@)[^ ]+) +(\(cached\) +)?(FAILED|TIMEOUT|FLAKY|NO STATUS|INCOMPLETE).*/\1/p' "$log" | sort -u)
  echo "RESULT $name with the change: exit $code, $passed passed, failing: ${failed:-none}"
  # 3: the build worked and a test failed.
  case $code in 0 | 3) ;; *) echo "RESULT $name: ERROR, not every test was built and run"; status=1 ;; esac
  [ "$passed" -gt 0 ] || { echo "RESULT $name: ERROR, no test ran"; status=1; }
  [ "$code" != 3 ] || [ -n "$failed" ] || { echo "RESULT $name: ERROR, can't read the failing tests"; status=1; }
  for t in $failed; do
    # The new test can't pass on the base.
    [ "$t" != "$new" ] || { echo "RESULT $t: FAULT OF THE CHANGE"; status=1; continue; }
    base=0 change=0
    (cd "$root" && git apply -R "$fix")
    run test $alone $yanked "$t" || base=$?
    (cd "$root" && git apply "$fix")
    run test $alone $yanked "$t" || change=$?
    case $base,$change in
      *,0) echo "RESULT $t: passes alone with the change (base exit $base), slow or flaky" ;;
      0,*) echo "RESULT $t: FAULT OF THE CHANGE, base passes, change exit $change"; status=1 ;;
      3,3) echo "RESULT $t: fails on the base too, not the change" ;;
      *) echo "RESULT $t: ERROR, base exit $base, change exit $change"; status=1 ;;
    esac
  done
  cd "$root"
}

# passed <name> <labels>: each label passed in the run of check <name>.
passed() {
  local name=$1 t
  shift
  for t in "$@"; do
    grep -qE "^$t +(\(cached\) +)?PASSED" "$RUNNER_TEMP/$name.log" &&
      echo "RESULT $t: passes with the change" ||
      { echo "RESULT $t: ERROR, not passed with the change"; status=1; }
  done
}

yanked=
core=//tests/core
popular=//tests/integration/popular_repos
case ${group:-selected} in
  selected)
    check selected . //go/runfiles/... $new $core/go_test:only_testmain_test $core/go_test:same_package_test \
      $core/go_test:external_importmap_test $core/output_groups:lib_test
    # Only compile examples without output, so they must still pass.
    passed selected //go/runfiles:runfiles_test //go/runfiles:example_test
    ;;
  edited)
    # The tests that the change edits, except for tests/bcr.
    tests="$core/coverage:issue3017_test $core/nogo/coverage:coverage_test $core/go_library:embedsrcs_simple_test
      $core/go_path:go_path_test $core/go_path/pkg/lib:go_default_test $core/output_groups:lib_test
      $core/go_test:external_importmap_test //tests/extras/gomock/reflective:client_test
      //tests/extras/gomock/source:client_test //tests/extras/gomock/source_with_importpath:client_test
      $(printf "$core/go_test:same_package_%s_test " $(seq 79))"
    check edited . $tests
    passed edited $tests
    ;;
  bcr)
    yanked=--allow_yanked_versions=all
    check bcr tests/bcr $yanked //...
    passed bcr //:mockable_test
    ;;
  popular) check popular . $popular/... ;;
  # The change affects every go_test: core and rest are all the others.
  core) check core . $core/... ;;
  rest) check rest . -- //... -//docs:all -$core/... -$popular/... ;;
  *) echo "RESULT ERROR: unknown group $group"; status=1 ;;
esac
echo "RESULT exit $status"
exit $status
