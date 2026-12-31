source "$(dirname "$0")/b12-common.sh" zig

case $RUNNER_OS in
  Windows) zig_cache=/c/Temp/zig-cache ;;
  macOS) zig_cache=/var/tmp/zig-cache ;;
  *) zig_cache=/tmp/zig-cache ;;
esac

target=//zig/tests/simple-binary:binary

new_build() {
  local output=$1
  shift
  b clean &&
    rm -rf "$zig_cache" &&
    b build --platforms=//zig/tests/platforms:x86_64-windows "$@" $target &&
    cp -f bazel-bin/zig/tests/simple-binary/binary.exe "$output" || { echo "build failed"; exit 2; }
}

same_twice() (
  new_build first.exe "$@"
  sleep 2
  new_build second.exe "$@"
  git hash-object first.exe second.exe
  cmp first.exe second.exe || { echo "two builds differ"; exit 1; }
)

use windows-reproducible.test
must_fail 'a Windows binary should not depend' b test //zig/tests:rules_test
must_fail 'two builds differ' same_twice

use windows-reproducible
must_pass same_twice
# Not covered by the change.
must_fail 'two builds differ' same_twice --compilation_mode=opt
must_pass b test //zig/tests:all
if [[ $RUNNER_OS == Windows ]]; then must_pass b run $target; fi
cd e2e/workspace
must_pass b test //simple-binary/... //simple-shared-library/... //c-sources/... //cc-dependencies/...
