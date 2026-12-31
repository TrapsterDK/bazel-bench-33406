source "$(dirname "$0")/small-fixes/common.sh"

# e2e/smoke/.bazelrc accepts a license. Without it only //windows_sdk can be built.
startup+=(--noworkspace_rc)

for version in 8.x 9.x; do
  export USE_BAZEL_VERSION=$version
  use headers-test
  cd e2e/smoke
  must_fail 'include_files_test +.*FAILED' b test --test_output=errors //windows_sdk:include_files_test

  use headers-test headers-fix
  cd e2e/smoke
  must_pass b test --test_output=errors //windows_sdk:include_files_test
done
