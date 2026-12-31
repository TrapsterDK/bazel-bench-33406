set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
root=$PWD
test=//asset_bundle/tests:macros_without_the_rules_flutter_name_test

git apply "$patches/flutter-macro-labels-test.patch"
cd e2e/packages
code=0
run test $test > "$root/base.log" 2>&1 || code=$?
tail -n 40 "$root/base.log"
[ "$code" != 0 ] || { echo "ERROR: passes without the fix"; exit 1; }
grep -q "No repository visible as '@rules_flutter'" "$root/base.log" || { echo "ERROR: failed for another reason"; exit 1; }
rm "$root/base.log"
cd "$root"
git apply "$patches/flutter-macro-labels-fix.patch"
cd e2e/packages
run test --test_output=errors $test
run test --test_output=errors //asset_bundle/tests/...
cd "$root"
run test --test_output=errors //flutter/tests/...
