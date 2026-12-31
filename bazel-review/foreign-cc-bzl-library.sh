# Does //foreign_cc/private:cc_toolchain_util build when Bazel only sees exported files?
# Each version is reported on its own: base must fail, the fix must pass.
. "$(dirname "$0")/held16-common.sh"
target=//foreign_cc/private:cc_toolchain_util
message="toolchain_utils.bzl' is not visible"
strict=--incompatible_no_implicit_file_export

check() {
  export USE_BAZEL_VERSION="$1"
  shift
  must_fail "$USE_BAZEL_VERSION $* without the fix" 1 "$message" build --lockfile_mode=off "$@" "$target"
  git apply "$bench/foreign-cc-bzl-library.patch"
  must_pass "$USE_BAZEL_VERSION $* with the fix" build --lockfile_mode=off "$@" "$target"
  git apply -R "$bench/foreign-cc-bzl-library.patch"
  bazel $startup shutdown
}

# For the record: with the default flags of these releases the target builds without the fix.
for version in 8.6.0 9.4.0; do
  export USE_BAZEL_VERSION="$version"
  must_pass "$version, default flags, without the fix" build --lockfile_mode=off "$target"
  bazel $startup shutdown
done
check 8.6.0 "$strict"
check 9.4.0 "$strict"
check 10.0.0rc5
exit "$status"
