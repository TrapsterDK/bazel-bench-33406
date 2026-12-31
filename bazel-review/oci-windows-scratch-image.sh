source "$(dirname "$0")/b12-common.sh" oci

target=//examples/push:image
image_dir=bazel-bin/examples/push/image

platform_of_image() {
  tr -d ' \r\n' <$image_dir/index.json | grep -o '"digest":"[^"]*"' || return 1
  cat $image_dir/blobs/sha256/* | tr -d ' \r\n' | grep -o '"architecture":"amd64"' || { echo "no platform"; return 1; }
}

use windows-scratch-image.test
must_fail 'expected the shell' b test --test_output=errors //oci/tests:windows_image_test
if [[ $RUNNER_OS == Windows ]]; then
  must_fail 'invalid JSON text' b build $target
fi

use windows-scratch-image
must_pass b test --test_output=errors //oci/tests:windows_image_test
must_pass b build $target
must_pass platform_of_image

if [[ $RUNNER_OS != Windows ]]; then
  must_pass b test --test_output=errors //oci/... //examples/push/...
  exit
fi

# examples/push uses the native sh_test, which Bazel 10 does not have.
target=//bazel10:image
image_dir=bazel-bin/bazel10/image
bazel10_package() {
  mkdir bazel10
  cat >bazel10/BUILD.bazel <<'END'
load("//oci:defs.bzl", "oci_image")

oci_image(
    name = "image",
    architecture = "amd64",
    os = "linux",
)
END
}

# Bazel 10 refuses a batch file whose arguments hold quotes.
export USE_BAZEL_VERSION=10.0.0rc5
use windows-scratch-image.test
bazel10_package
must_fail 'dangerous characters for batch file' b build $target
use windows-scratch-image
bazel10_package
must_pass b build $target
must_pass platform_of_image
