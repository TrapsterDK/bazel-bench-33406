# Sourced. The new analysis test: fails on the base because of the module map, passes with the change.
suite=//test/layering_check:modulemap_config_test
use test
rc=0
b test --test_output=errors "$suite" > "$log" 2>&1 || rc=$?
tail -30 "$log" | cut -c1-600
if [ "$rc" = 3 ] && grep -q 'layering_check.modulemap is in the target configuration' "$log"; then
  echo "RESULT analysis test, base: fails for the module map, as expected"
else
  echo "RESULT analysis test, base: exit $rc, not the expected failure"; status=1
fi
use test fix
rc=0
b test //test/layering_check/... > "$log" 2>&1 || rc=$?
tail -20 "$log" | cut -c1-600
passed=$(grep -cE '^//.* PASSED' "$log" || true)
new=$(grep -cE "^$suite .*PASSED" "$log" || true)
echo "RESULT layering check package, change: exit $rc, $passed passed, the new test passed $new times"
[ "$rc" = 0 ] && [ "$new" = 1 ] || status=1
