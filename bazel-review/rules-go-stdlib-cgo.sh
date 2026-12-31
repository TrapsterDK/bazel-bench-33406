# GoStdlib supports path mapping with cgo, on top of the stacked PR.
set -eu
. ../bench/bazel-review/test-then-fix.sh
fails_then_passes rules-go-stdlib-cgo //tests/core/path_mapping:path_mapping_test "contains an unstripped config segment"
run test --test_output=errors //go/tools/builders:stdliblist_test
run test --keep_going --test_output=errors //go/tools/builders/... //go/tools/gopackagesdriver/... //tests/core/path_mapping/... //tests/core/stdlib/... //tests/core/cgo/... //tests/core/go_binary/... //tests/core/coverage/... //tests/core/race/...
