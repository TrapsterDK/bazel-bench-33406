# Strict deps with the ast method check only what the Scala 2 sources name, in transitive mode: before and after.
# The test patch also holds the option that passes the mode, so the base fails for the report itself.
set -eu
change=rules-scala-strict-deps
. ../bench/bazel-review/rules-scala-part.sh
git apply "$patches/$change-test.patch"
code=0
run build --extra_toolchains=//test/toolchains:ast_transitive_deps_strict_deps_error //test/strict_dependency:uses_inferred_type > base.log 2>&1 || code=$?
tail -n 30 base.log
[ "$code" = 1 ] && grep -q "inferred_type' is used but isn't explicitly declared" base.log || { echo "ERROR: exit code $code, or another failure"; exit 1; }
echo "RESULT base: uses_inferred_type fails in transitive mode"
rm base.log
git apply -R "$patches/$change-test.patch"
fails_then_passes $change //third_party/dependency_analyzer/src/test:ast_used_jar_finder_test "strict deps ignore what the source does not name"
echo "RESULT base: ast_used_jar_finder_test fails, fix: passes"
run test --test_output=errors //test/strict_dependency:uses_inferred_type_test //test/strict_dependency:uses_inferred_type_plus_one_test
echo "RESULT fix: uses_inferred_type builds in transitive mode and is still reported in plus-one mode"
