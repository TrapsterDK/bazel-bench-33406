set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
tests=//src/tools/javatests/com/google/devtools/build/android/aapt2
fails_then_passes android-asset-separators $tests:ResourceLinkerTest testLink_backslashesInAssetNames_becomeSlashes
run test --test_output=errors $tests/...
