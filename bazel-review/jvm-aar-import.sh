# A Maven repository with only jars must not load, and so not fetch, rules_android.
. "$(dirname "$0")/held16-common.sh"
export USE_BAZEL_VERSION=9.4.0
source="$PWD"
app="$RUNNER_TEMP/app"
mkdir "$app"
cat > "$app/MODULE.bazel" <<M
bazel_dep(name = "rules_jvm_external", version = "0.0")
local_path_override(module_name = "rules_jvm_external", path = "$source")

maven = use_extension("@rules_jvm_external//:extensions.bzl", "maven")
maven.install(
    artifacts = ["org.hamcrest:hamcrest-core:1.3"],
    repositories = ["https://repo1.maven.org/maven2"],
)
use_repo(maven, "maven")
M
touch "$app/BUILD.bazel"

# fetched NAME yes|no: is rules_android in a new output base after the fetch?
fetched() {
  local base="$RUNNER_TEMP/ob-$1" found=no
  startup="--nohome_rc --output_base=$base"
  cd "$app"
  must_pass "fetch, $1" fetch @maven//:all
  ! ls "$base/external" | grep -qE '^rules_android\+$' || found=yes
  if [ "$found" = "$2" ]; then result "rules_android fetched, $1" "$found" ok; else result "rules_android fetched, $1" "$found, expected $2" bad; fi
  ls "$base/external" | wc -l
  bazel $startup shutdown
  cd "$source"
}

fetched base yes
git apply "$bench/jvm-aar-import-fix.patch"
fetched fix no
git apply "$bench/jvm-aar-import-test.patch"
startup="--nohome_rc"
must_pass "unit tests with the fix" test //tests/unit:all

# The added test must notice when the load statement is always written.
sed -i 's/^    if "aar_import(" not in generated_imports:$/    if False:/' private/rules/coursier.bzl
grep -q '^    if False:$' private/rules/coursier.bzl
must_fail "unit tests with the condition removed" 3 'Expected "", but got "load(' test --test_output=errors //tests/unit:all
exit "$status"
