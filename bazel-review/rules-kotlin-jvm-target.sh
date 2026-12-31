. ../bench/bazel-review/rules-kotlin-common.sh
label=//src/test/kotlin/io/bazel/kotlin:JavacJvmTargetAssertionTest
fallback=//src/test/starlark/internal/jvm:javac_jvm_target_tests

use jvm-target-test
must_fail 'Kotlin half' t "$label"
must_fail "no field or method 'java_toolchain_jvm_target'" t "$fallback"

use jvm-target-test jvm-target-fix
must_pass t "$label" "$fallback"
unit_tests
