. ../bench/bazel-review/rules-kotlin-common.sh
use common-srcs-test common-srcs-fix
package=src/test/data/jvm/kapt
cp -r src/test/data/jvm/basic/multiplatform "$package/"
cat >>"$package/BUILD" <<'EOF'

kt_jvm_library(
    name = "ap_common_srcs",
    srcs = [
        "kotlin/TestKtValue.kt",
        "multiplatform/common/Greeting.kt",
        "multiplatform/jvm/Platform.kt",
    ],
    common_srcs = ["multiplatform/common/Greeting.kt"],
    plugins = [":autovalue"],
    deps = ["@kotlin_rules_maven//:com_google_auto_value_auto_value_annotations"],
)
EOF

for btapi in False True; do
  must_pass b build --//kotlin/settings:experimental_build_tools_api=$btapi "//$package:ap_common_srcs"
  unzip -l "bazel-bin/$package/ap_common_srcs.jar" >jar.txt
  for class in kapt/kotlin/AutoValue_TestKtValue multiplatform/GreetingKt multiplatform/Platform; do
    grep "$class.class" jar.txt || { cat jar.txt; echo "WRONG: no $class"; exit 1; }
  done
done
