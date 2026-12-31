# gopackagesdriver answers a pattern with the go_binary targets that have sources and no transition.
set -eu
. ../bench/bazel-review/test-then-fix.sh
fails_then_passes rules-go-driver-binaries //go/tools/gopackagesdriver:gopackagesdriver_test "Expected roots \[//cmd:lib //cmd:with_srcs\], got \[//cmd:lib\] roots"
echo "RESULT pattern: fails on the base, passes with the fix"
# With "except" turned into "union", the answer has every binary. This shows that the test sees each
# binary that the query leaves out.
builder=go/tools/gopackagesdriver/bazel_json_builder.go
cp $builder builder.keep
sed -i 's/` except attr(/` union attr(/' $builder
[ "$(grep -c '` union attr(' $builder)" = 3 ] || { echo "ERROR: the query was not changed"; exit 1; }
code=0
run test --test_output=errors //go/tools/gopackagesdriver:gopackagesdriver_test > all.log 2>&1 || code=$?
tail -n 40 all.log
[ "$code" = 3 ] || { echo "ERROR: exit code $code without the exclusions, not 3"; exit 1; }
for name in goos gotags linkmode msan pgoprofile pure race; do
  grep -Eq "Expected roots .*, got \[(.* )?//cmd:$name[] ]" all.log || { echo "ERROR: $name is not in the answer"; exit 1; }
done
echo "RESULT exclusions: the test sees all seven binaries that set an attribute"
mv builder.keep $builder
rm all.log
# The test above has no importpath query. With a scope, it finds the binary by its importpath.
mkdir -p scoped
cat > scoped/BUILD.bazel <<'BUILD'
load("//go:def.bzl", "go_binary")
go_binary(name = "tool", srcs = ["main.go"], importpath = "example.com/scoped/tool")
BUILD
printf 'package main\n\nfunc main() {}\n' > scoped/main.go
root=$PWD
run build //go/tools/gopackagesdriver:gopackagesdriver
# Bazel 7 has no --quiet, so stderr goes to a file.
driver=$(bazel cquery --noannounce_rc --output=files //go/tools/gopackagesdriver:gopackagesdriver 2> cquery.log) ||
  { tail -n 40 cquery.log; echo "ERROR: cquery failed"; exit 1; }
[ -x "$driver" ] || { tail -n 40 cquery.log; echo "ERROR: no driver at '$driver'"; exit 1; }
rm cquery.log
echo '{}' | BUILD_WORKSPACE_DIRECTORY=$root BUILD_WORKING_DIRECTORY=$root GOPACKAGESDRIVER_BAZEL_QUERY_SCOPE=//scoped/... \
  "$driver" example.com/scoped/tool > out.json
grep -q '"Roots":\["[@]*//scoped:tool"\]' out.json || { head -c 2000 out.json; echo "ERROR: the scoped query misses the binary"; exit 1; }
echo "RESULT scoped importpath query finds the binary"
rm -rf scoped out.json
run test --keep_going --test_output=errors //go/tools/gopackagesdriver/... //tests/core/starlark/packagedriver/... > covering.log 2>&1 ||
  { tail -n 100 covering.log; exit 1; }
grep -E "^//.* PASSED|^Executed" covering.log
[ "$(grep -c "^//tests/core/starlark/packagedriver.* PASSED" covering.log)" = 1 ] || { echo "ERROR: the aspect test did not run"; exit 1; }
rm covering.log
echo "RESULT covering tests passed"
