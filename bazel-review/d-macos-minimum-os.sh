set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh

minos() {
  run build --macos_minimum_os=12.0 //d/tests/simple_d_library
  find -L bazel-bin/d/tests/simple_d_library -name '*.a' -exec otool -l {} + | awk '$1 == "minos" { print $2 }' | sort -u
}

for version in 7.x 8.x 9.x; do
  export USE_BAZEL_VERSION=$version
  echo "== Bazel $version"
  if [ "$RUNNER_OS" = macOS ]; then
    before=$(minos | tail -n 1)
    echo "minos without the fix: $before, on macOS $(sw_vers -productVersion)"
    case "$before" in "" | 12.0) echo "ERROR: the bug does not show"; exit 1 ;; esac
    fails_then_passes d-macos-minimum-os //d/tests/macos_minimum_os:macos_minimum_os_test 'Expected "12.0"'
    after=$(minos | tail -n 1)
    echo "minos with the fix: $after"
    [ "$after" = 12.0 ]
  else
    git apply "$patches/d-macos-minimum-os-test.patch" "$patches/d-macos-minimum-os-fix.patch"
  fi
  run test --test_output=errors //...
  bazel $startup shutdown
  git reset -q --hard
  git clean -fdq d
done
