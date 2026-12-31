source "$(dirname "$0")/small-fixes/common.sh"

for version in 7.7.1 9.x; do
  export USE_BAZEL_VERSION=$version
  use lockfile-test
  must_fail 'lockfile_unique_dependencies +.*FAILED' b test --test_output=errors //apt/tests/...

  use lockfile-test lockfile-fix
  must_pass b test --test_output=errors //apt/tests/...
  for folder in smoke toolchains; do
    cd "$root/e2e/$folder"
    must_pass b test --test_output=errors //...
  done
done
