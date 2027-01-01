# What a build of one jar artifact fetches, with and without the load of aar_import.
set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
patches=$(realpath "$patches")
unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK ANDROID_NDK_HOME ANDROID_NDK_ROOT ANDROID_NDK_LATEST_HOME
root=$PWD
ws=$RUNNER_TEMP/ws
mkdir -p "$ws"
cat > "$ws/MODULE.bazel" <<M
bazel_dep(name = "rules_jvm_external", version = "0.0.0")
local_path_override(module_name = "rules_jvm_external", path = "$root")
maven = use_extension("@rules_jvm_external//:extensions.bzl", "maven")
maven.install(artifacts = ["org.hamcrest:hamcrest:3.0"], repositories = ["https://repo1.maven.org/maven2"])
use_repo(maven, "maven")
M
echo 'alias(name = "jar", actual = "@maven//:org_hamcrest_hamcrest")' > "$ws/BUILD.bazel"

fetched() { # NAME VERSION
  local base=$RUNNER_TEMP/$1-$2
  (cd "$ws" && USE_BAZEL_VERSION=$2 bazel --output_base="$base" build $opts --lockfile_mode=off //:jar) > "$RUNNER_TEMP/log" 2>&1 ||
    { tail -60 "$RUNNER_TEMP/log"; echo "RESULT Bazel $2, $1: the build fails"; exit 1; }
  (cd "$ws" && USE_BAZEL_VERSION=$2 bazel --output_base="$base" shutdown --noannounce_rc)
  find "$base/external" -mindepth 1 -maxdepth 1 \( -type d -o -type l \) -printf '%f\n' | sort > "$RUNNER_TEMP/$1-$2.txt"
  grep '^load' "$base"/external/*maven/BUILD* | cut -c1-200 || true
  echo "RESULT Bazel $2, $1: $(wc -l < "$RUNNER_TEMP/$1-$2.txt") repositories, $(du -sLm "$base/external" 2>/dev/null | cut -f1) MiB, rules_android fetched: $(grep -qx 'rules_android+' "$RUNNER_TEMP/$1-$2.txt" && echo yes || echo no)"
}

for version in 8.6.0 9.4.0; do fetched base $version; done
git apply "$patches/jvm-aar-on-demand-test.patch"
if run test //tests/unit:all > "$RUNNER_TEMP/log" 2>&1; then echo "RESULT the test passes without the change"; exit 1; fi
grep -m 3 get_aar_import_statement_or_empty_str "$RUNNER_TEMP/log" || { tail -40 "$RUNNER_TEMP/log"; echo "RESULT the test fails for another reason"; exit 1; }
git apply "$patches/jvm-aar-on-demand-fix.patch"
for version in 8.6.0 9.4.0; do
  fetched change $version
  echo "only without the change, Bazel $version:"
  comm -23 "$RUNNER_TEMP/base-$version.txt" "$RUNNER_TEMP/change-$version.txt"
  echo "only with the change, Bazel $version:"
  comm -13 "$RUNNER_TEMP/base-$version.txt" "$RUNNER_TEMP/change-$version.txt"
done
cd "$root"
run test --test_output=errors //tests/unit/...
echo "RESULT //tests/unit/... passes"
