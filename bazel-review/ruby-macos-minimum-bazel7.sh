source "$(dirname "$0")/ruby/common.sh"
export USE_BAZEL_VERSION=7.x

example() {
  use "$@"
  cd examples/gem
  echo 4.0.7 >.ruby-version
}

example
must_pass b version
must_pass b test --nocache_test_results --test_output=errors ...

# The previous version of the change reads a field that Bazel 7 does not have.
example macos-minimum-os.before
must_fail 'macos_minimum_os_flag' b build --macos_minimum_os=12.0 @bundle//:bundle

example macos-minimum-os
must_pass b test --macos_minimum_os=12.0 --nocache_test_results --test_output=errors ...
