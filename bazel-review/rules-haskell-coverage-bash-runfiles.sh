# Builds a haskell_test with Bazel 9, and runs the tests with the Bazel version of the repository.
# Bazel 9 also needs one more load statement, which is https://github.com/tweag/rules_haskell/pull/2484.
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-coverage-bash-runfiles
checkout=$(realpath ..)
demo=$temp/demo
mkdir "$demo"
cat > "$demo/MODULE.bazel" <<MODULE
module(name = "demo")

bazel_dep(name = "rules_haskell", version = "1.0")
local_path_override(
    module_name = "rules_haskell",
    path = "$checkout",
)
MODULE
cat > "$demo/BUILD.bazel" <<'BUILD'
load("@rules_haskell//haskell:defs.bzl", "haskell_test", "haskell_toolchain_library")

haskell_toolchain_library(name = "base")

haskell_test(
    name = "test",
    srcs = ["Main.hs"],
    deps = [":base"],
)
BUILD
echo 'main = print (6 * 7)' > "$demo/Main.hs"
demo_flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"

cd "$demo"
export USE_BAZEL_VERSION=9.4.0
run_bazel build $demo_flags //:test
grep -E '^ERROR' "$temp/log" | cut -c1-500 | head -5 || true
echo "RESULT Bazel 9 without the load statement of #2484: exit $rc"
sed -i 's|^load("@rules_cc//cc:defs.bzl", "cc_common")$|&\nload("@rules_cc//cc/toolchains:cc_toolchain_config_info.bzl", "CcToolchainConfigInfo")|' "$checkout/haskell/cc_toolchain_config.bzl"
grep -q 'CcToolchainConfigInfo")' "$checkout/haskell/cc_toolchain_config.bzl"
must_fail "Bazel 9, without the fix" 'must produce a single file' build $demo_flags //:test
git -C "$checkout" apply "$temp/fix.patch"
must_pass "Bazel 9 test, with the fix" test $demo_flags --test_output=errors //:test
must_pass "Bazel 9 coverage, with the fix" coverage $demo_flags --test_output=all //:test
grep -E 'expressions used' "$temp/log" || true
result "coverage reports with Bazel 9" "$(grep -c 'expressions used' "$temp/log" || true)" 1
bazel shutdown

unset USE_BAZEL_VERSION
cd "$checkout"
git checkout -q -- haskell/cc_toolchain_config.bzl
cd rules_haskell_tests
must_pass "coverage with the Bazel of the repository" coverage $flags --test_output=all //tests/binary-simple/... //tests/two-libs/...
reports=$(grep -c 'expressions used' "$temp/log" || true)
if [ "$reports" = 0 ]; then result "coverage reports" 0 "more than 0"; else echo "RESULT coverage reports: $reports"; fi
all_tests
finish
