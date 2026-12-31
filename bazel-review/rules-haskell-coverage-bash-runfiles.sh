# Builds a haskell_test with Bazel 9, and runs the tests with the Bazel version of the repository.
# Before Bazel 9 reaches the fault, it needs other things. They are only in the demo module and this checkout:
# - rules_sh 0.5.0: 0.4.0 loads get_cpu_value from @bazel_tools
# - rules_nodejs 6.7.3 and aspect_bazel_lib 2.19.2: older versions use incompatible_use_toolchain_transition, or
#   CcInfo without a load
# - aspect_rules_js 1.42.0: older versions bring rules_go 0.39.1, which uses CcInfo without a load. Newer major
#   versions have no npm/npm_import.bzl, which rules_haskell loads
# - the load statement of https://github.com/tweag/rules_haskell/pull/2484
set -eu
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-coverage-bash-runfiles
checkout=$(realpath ..)
demo=$temp/demo
mkdir "$demo"
demo_module() {
  cat > "$demo/MODULE.bazel" <<MODULE
module(name = "demo")

bazel_dep(name = "rules_haskell", version = "1.0")
local_path_override(
    module_name = "rules_haskell",
    path = "$checkout",
)
MODULE
  local override
  for override in "$@"; do
    printf 'single_version_override(\n    module_name = "%s",\n    version = "%s",\n)\n' "${override%=*}" "${override#*=}" >> "$demo/MODULE.bazel"
  done
}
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
rules_sh=rules_sh=0.5.0
rules_js=aspect_rules_js=1.42.0
rules_nodejs=rules_nodejs=6.7.3
bazel_lib=aspect_bazel_lib=2.19.2

add_load() {
  sed -i 's|^load("@rules_cc//cc:defs.bzl", "cc_common")$|&\nload("@rules_cc//cc/toolchains:cc_toolchain_config_info.bzl", "CcToolchainConfigInfo")|' "$checkout/haskell/cc_toolchain_config.bzl"
  grep -q 'CcToolchainConfigInfo")' "$checkout/haskell/cc_toolchain_config.bzl"
}
remove_load() { git -C "$checkout" checkout -q -- haskell/cc_toolchain_config.bzl; }

# needed <what>: the analysis fails when one of these things is missing.
needed() {
  run_bazel build $demo_flags --nobuild //:test
  grep -E '(^|[^a-z])(ERROR|Error)' "$temp/log" | sort -u | cut -c1-600 | head -8 || true
  if [ "$rc" = 0 ]; then echo "RESULT Bazel 9 without $1: passes, so it is not needed"; else echo "RESULT Bazel 9 without $1: exit $rc"; fi
}

cd "$demo"
export USE_BAZEL_VERSION=9.4.0
result "Bazel version of the demo" "$(bazel --version)" "bazel 9.4.0"
demo_module $rules_sh $rules_js $rules_nodejs $bazel_lib
add_load
must_pass "module graph" mod graph --noannounce_rc --color=no --curses=no
for module in $rules_sh $rules_js $rules_nodejs $bazel_lib; do
  name=${module%=*}
  result "version of $name" "$(grep -oE "(^|[^a-z_])$name@[^ ]+" "$temp/log" | sed 's/.*@//' | sort -u | paste -sd' ')" "${module#*=}"
done
must_fail "Bazel 9, without the fix" 'in [$_]bash_runfiles attribute of .*haskell_test rule .* must produce a single file' build $demo_flags //:test
git -C "$checkout" apply "$temp/fix.patch"
must_pass "Bazel 9 test, with the fix" test $demo_flags --test_output=errors //:test
result "tests run with Bazel 9" "$(grep -cE '^//:test +PASSED' "$temp/log" || true)" 1
must_pass "Bazel 9 coverage, with the fix" coverage $demo_flags --test_output=all //:test
grep -E 'expressions used' "$temp/log" || true
result "coverage reports with Bazel 9" "$(grep -c 'expressions used' "$temp/log" || true)" 1
if [ "$status" != 0 ]; then finish; fi

demo_module $rules_js $rules_nodejs $bazel_lib
needed "rules_sh 0.5.0"
demo_module $rules_sh $rules_nodejs $bazel_lib
needed "aspect_rules_js 1.42.0"
demo_module $rules_sh $rules_js $bazel_lib
needed "rules_nodejs 6.7.3"
demo_module $rules_sh $rules_js $rules_nodejs
needed "aspect_bazel_lib 2.19.2"
demo_module $rules_sh $rules_js $rules_nodejs $bazel_lib
remove_load
needed "the load statement of #2484"
bazel shutdown

unset USE_BAZEL_VERSION
cd "$checkout/rules_haskell_tests"
must_pass "coverage with the Bazel of the repository" coverage $flags --test_output=all //tests/binary-simple/... //tests/two-libs/...
reports=$(grep -c 'expressions used' "$temp/log" || true)
if [ "$reports" = 0 ]; then result "coverage reports" 0 "more than 0"; else echo "RESULT coverage reports: $reports"; fi
all_tests
finish
