# gopackagesdriver answers a pattern with the go_binary targets that have sources.
set -eu
. ../bench/bazel-review/test-then-fix.sh
fails_then_passes rules-go-driver-binaries //go/tools/gopackagesdriver:gopackagesdriver_test "Expected roots \[//cmd:c_shared //cmd:lib //cmd:plan9 //cmd:with_srcs\]"
echo "RESULT pattern: fails on the base, passes with the fix"
# With the order of the files turned round, the plan9 binary replaces os, with both names of its
# output directory. This shows that the order matters and that real build events are read right. c_shared goes, or its os could win.
driver=go/tools/gopackagesdriver
cp $driver/bazel.go bazel.go.keep
cp $driver/gopackagesdriver_test.go driver_test.go.keep
sed -i 's/if untransitioned\[set.id\] {/if !untransitioned[set.id] {/' $driver/bazel.go
! cmp -s $driver/bazel.go bazel.go.keep || { echo "ERROR: the order was not turned round"; exit 1; }
python3 - <<'PY'
p = "go/tools/gopackagesdriver/gopackagesdriver_test.go"
s = open(p).read()
start = s.index('go_binary(\n    name = "c_shared"')
s = s[:start] + s[s.index("go_binary(", start + 1):]
open(p, "w").write(s)
PY
for want in "bazel_test:got \[/" "gopackagesdriver_test:Expected os files"; do
  code=0
  run test --test_output=errors "//$driver:${want%%:*}" > order.log 2>&1 || code=$?
  tail -n 40 order.log
  [ "$code" = 3 ] || { echo "ERROR: ${want%%:*}: exit code $code with the wrong order, not 3"; exit 1; }
  grep -q "${want#*:}" order.log || { echo "ERROR: ${want%%:*} failed for another reason"; exit 1; }
  [ "${want%%:*}" = bazel_test ] || [ "$(grep -o -- "--- FAIL: TestBinaryPatternLookup/--experimental_platform_in_output_dir=[a-z]*" order.log | sort -u | wc -l)" = 2 ] ||
    { echo "ERROR: not wrong with both values of the flag"; exit 1; }
  echo "RESULT order: ${want%%:*} fails when the transitioned files win"
done
mv bazel.go.keep $driver/bazel.go
mv driver_test.go.keep $driver/gopackagesdriver_test.go
rm order.log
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
run test --keep_going --test_output=errors //go/tools/gopackagesdriver/... //tests/core/starlark/packagedriver/... > covering.log 2>&1 ||
  { tail -n 100 covering.log; exit 1; }
grep -E "^//.* PASSED|^Executed" covering.log
[ "$(grep -c "^//tests/core/starlark/packagedriver.* PASSED" covering.log)" = 7 ] || { echo "ERROR: not the seven aspect tests"; exit 1; }
rm covering.log
echo "RESULT covering tests passed"
