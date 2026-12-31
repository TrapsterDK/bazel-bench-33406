. ../bench/bazel-review/rules-kotlin-common.sh
starlark=//src/test/starlark/internal/jvm:common_srcs_tests
builder=//src/test/kotlin/io/bazel/kotlin/builder/tasks:KotlinBuilderSandboxTest
library=//src/test/data/jvm/basic:test_common_srcs_lib

use common-srcs-test
must_fail "no such attribute 'common_srcs'" t "$starlark"
must_fail 'Xcommon-sources' t "$builder"

use common-srcs-test common-srcs-fix
must_pass t "$starlark" "$builder"
must_pass t --test_filter=testCommonSources //src/test/kotlin/io/bazel/kotlin:KotlinJvmBasicAssertionTest
must_pass b build --//kotlin/settings:experimental_build_tools_api=True "$library"
must_pass t //docs/...
unit_tests
