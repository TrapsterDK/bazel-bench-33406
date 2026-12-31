. ../bench/bazel-review/rules-kotlin-common.sh
label=//src/test/kotlin/io/bazel/kotlin:KotlinJvmAssociatesBasicVisibilityTest

use associates-alone-test
must_fail 'Dependencies from several different kotlin modules cannot be associated' t "$label"

use associates-alone-test associates-alone-fix
must_pass t "$label"
must_pass t --nocache_test_results --//kotlin/settings:experimental_build_tools_api=True "$label"
must_pass t //docs/...
unit_tests
