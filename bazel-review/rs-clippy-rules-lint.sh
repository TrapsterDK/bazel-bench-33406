# Does the Clippy aspect of rules_lint main work with rules_rs, before and after the change?
# It reads rust_toolchain.clippy_driver, which the change no longer sets.
source "$(dirname "$0")/held-issues-common.sh" rs
export USE_BAZEL_VERSION=9.3.1
lint=$(mktemp -d)
git clone -q https://github.com/bazel-contrib/rules_lint "$lint"
git -C "$lint" checkout -q f6837ce20af443c6fde28da3b569cfff43d65ba1
printf '\nlocal_path_override(\n    module_name = "rules_rs",\n    path = "%s",\n)\n' "$root" >>"$lint/examples/rust/MODULE.bazel"

lint_example() {
  (cd "$lint/examples/rust" && b build --config=lint --output_groups=rules_lint_human //src:ok_binary)
}

use
must_pass lint_example
echo "RESULT: rules_lint works on the base"

use clippy-own-toolchain
if lint_example >"$log" 2>&1; then
  echo "RESULT: rules_lint works with the change"
else
  grep -E -m 10 'ERROR|Error|clippy' "$log" || tail -n 60 "$log"
  echo "RESULT: rules_lint BREAKS with the change"
fi
