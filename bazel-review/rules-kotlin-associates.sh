. ../bench/bazel-review/rules-kotlin-common.sh
label=//src/test/kotlin/io/bazel/kotlin:KotlinJvmAssociatesBasicVisibilityTest

use common-srcs-test common-srcs-fix associates-test
must_fail 'Dependencies from several different kotlin modules cannot be associated' t "$label"

use common-srcs-test common-srcs-fix associates-test associates-fix
must_pass t "$label"
must_pass t --//kotlin/settings:experimental_build_tools_api=True "$label"
must_pass t //docs/...
unit_tests
