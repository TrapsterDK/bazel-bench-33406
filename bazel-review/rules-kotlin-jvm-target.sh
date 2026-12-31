. ../bench/bazel-review/rules-kotlin-common.sh
label=//src/test/kotlin/io/bazel/kotlin:JavacJvmTargetAssertionTest

use jvm-target-test
must_fail 'Kotlin half' t "$label"

use jvm-target-test jvm-target-fix
must_pass t "$label"
unit_tests
