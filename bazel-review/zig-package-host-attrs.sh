# The analysis test must fail without the fix and pass with it. The server stays up across the
# change, because an earlier run failed once on a generated file of the old version.
. "$(dirname "$0")/held16-common.sh"
stale="does not contain symbol"
git apply "$bench/zig-package-host-attrs-test.patch"
must_fail "without the fix" 3 'Expected "[]", but got "[' test //zig/tests:all
git apply "$bench/zig-package-host-attrs-fix.patch"
rc=0
b test //zig/tests:all > "$log" 2>&1 || rc=$?
tail -40 "$log" | cut -c1-1500
if [ "$rc" != 0 ] && grep -qF "$stale" "$log"; then
  result "same server after the change" "a stale generated file, exit $rc" bad
else
  result "same server after the change" "exit $rc" "$([ "$rc" = 0 ] && echo ok || echo bad)"
fi
bazel $startup shutdown
must_pass "new server with the fix" test //zig/tests:all
cd e2e/workspace
must_pass "package import with the fix" test //zig-package-import/...
exit "$status"
