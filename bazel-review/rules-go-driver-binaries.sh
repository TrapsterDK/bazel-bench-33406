# gopackagesdriver answers a pattern with the go_binary targets that have sources.
set -eu
. ../bench/bazel-review/test-then-fix.sh
fails_then_passes rules-go-driver-binaries //go/tools/gopackagesdriver:gopackagesdriver_test "Expected roots \[//cmd:lib //cmd:with_srcs\]"
echo "RESULT pattern: fails on the base, passes with the fix"
# The test above has no importpath query. With a scope, it finds the binary by its importpath.
mkdir -p scoped
cat > scoped/BUILD.bazel <<'BUILD'
load("//go:def.bzl", "go_binary")
go_binary(name = "tool", srcs = ["main.go"], importpath = "example.com/scoped/tool")
BUILD
printf 'package main\n\nfunc main() {}\n' > scoped/main.go
root=$PWD
run build //go/tools/gopackagesdriver:gopackagesdriver
echo '{}' | BUILD_WORKSPACE_DIRECTORY=$root BUILD_WORKING_DIRECTORY=$root GOPACKAGESDRIVER_BAZEL_QUERY_SCOPE=//scoped/... \
  "$(bazel --quiet cquery --noannounce_rc --output=files //go/tools/gopackagesdriver:gopackagesdriver)" example.com/scoped/tool > out.json
grep -q '"Roots":\["[@]*//scoped:tool"\]' out.json || { head -c 2000 out.json; echo "ERROR: the scoped query misses the binary"; exit 1; }
echo "RESULT scoped importpath query finds the binary"
rm -rf scoped out.json
run test --keep_going --test_output=errors //go/tools/gopackagesdriver/...
echo "RESULT covering tests passed"
