# stdlib.pkg.json names the real paths of the archives with path mapping.
set -eu
. ../bench/bazel-review/test-then-fix.sh
fails_then_passes rules-go-stdlib-list //go/tools/gopackagesdriver:gopackagesdriver_test "TestStdlibExportFilesWithPathMapping"
run test --keep_going --test_output=errors //go/tools/gopackagesdriver/... //tests/core/path_mapping/... //tests/core/stdlib/... //tests/core/starlark/packagedriver/...
