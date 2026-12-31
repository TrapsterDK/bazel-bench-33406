. ../bench/bazel-review/rules-kotlin-common.sh
label=//src/test/kotlin/io/bazel/kotlin:KotlinJvmBasicAssertionTest
use
where bash
code=0
t --test_output=all "$label" || code=$?
echo "RESULT base: exit $code"
