source "$(dirname "$0")/ruby/common.sh"
export USE_BAZEL_VERSION=7.x

example() {
  use "$@"
  cd examples/gem
  echo 4.0.7 >.ruby-version
}

# On Bazel 7 the example's shell wrapper runs lib/gem.rb instead of rake, with and without the change.
tests() {
  must_fail 'shell_wrapper_test: line 24: .*/lib/gem.rb: Permission denied' b test "$@" --nocache_test_results --test_output=errors //:shell_wrapper_test
  must_pass b test "$@" --nocache_test_results --test_output=errors -- ... -//:shell_wrapper_test
}

example
must_pass b version
tests

# The previous version of the change reads a field that Bazel 7 does not have.
example macos-minimum-os.before
must_fail 'macos_minimum_os_flag' b build --macos_minimum_os=12.0 @bundle//:bundle

example macos-minimum-os
tests
tests --macos_minimum_os=12.0
