source "$(dirname "$0")/b12-common.sh" oci

target=//examples/push:image

platform_of_image() {
  tr -d ' \r\n' <bazel-bin/examples/push/image/index.json | grep -o '"digest":"[^"]*"' || return 1
  cat bazel-bin/examples/push/image/blobs/sha256/* | tr -d ' \r\n' | grep -o '"architecture":"amd64"' || { echo "no platform"; return 1; }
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

# Bazel 10 refuses a batch file whose arguments hold quotes.
export USE_BAZEL_VERSION=10.0.0rc5
use windows-scratch-image.test
must_fail 'dangerous characters for batch file' b build $target
use windows-scratch-image
must_pass b build $target
must_pass platform_of_image
