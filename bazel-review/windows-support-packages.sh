source "$(dirname "$0")/small-fixes/common.sh"

# e2e/smoke/.bazelrc accepts a license. Without it only //msvc_runtime can be built.
startup+=(--noworkspace_rc)

for version in 8.x 9.x; do
  export USE_BAZEL_VERSION=$version
  use packages-test
  cd e2e/smoke
  must_fail 'packages_test +.*FAILED' b test --test_output=errors //msvc_runtime:packages_test

  use packages-test packages-fix
  cd e2e/smoke
  must_pass b test --test_output=errors //msvc_runtime:packages_test
done
