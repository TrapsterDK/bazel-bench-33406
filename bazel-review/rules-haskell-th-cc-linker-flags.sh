# Checks that GHC gets the linker flags of the cc toolchain when it links modules for Template
# Haskell. Without the fix it must not find a library in a directory that only these flags name.
set -eu
git apply "$(realpath ../bench/bazel-review/rules-haskell-th-cc-linker-flags.patch)"
git diff -- haskell > "$RUNNER_TEMP/fix.patch"
flags="--config=linux-bindist --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

lib="$RUNNER_TEMP/foo"
mkdir -p "$lib"
echo 'int foo(void) { return 42; }' > "$lib/foo.c"
gcc -fPIC -c "$lib/foo.c" -o "$lib/foo.o"
ar rcs "$lib/libfoo.a" "$lib/foo.o"
package=rules_haskell_tests/tests/th_linker_flags
mkdir -p "$package"
cat > "$package/BUILD.bazel" <<'BUILD'
load("@rules_haskell//haskell:defs.bzl", "haskell_library")

haskell_library(
    name = "lib",
    testonly = True,
    srcs = ["A.hs", "B.hs"],
    ghcopts = ["-optl-lfoo"],
    deps = [
        "//tests/hackage:base",
        "//tests/hackage:template-haskell",
    ],
)
BUILD
cat > "$package/A.hs" <<'HS'
module A where

import Language.Haskell.TH

foreign import ccall "foo" foo :: IO Int

fooExp :: Q Exp
fooExp = runIO foo >>= litE . integerL . fromIntegral
HS
cat > "$package/B.hs" <<'HS'
{-# LANGUAGE TemplateHaskell #-}

module B where

import A

b :: Int
b = $(fooExp)
HS
example="--repo_env=BAZEL_LINKOPTS=-lstdc++:-lm:-L$lib //tests/th_linker_flags:lib"

# Builds splices that load a second module, with flags that are only for executables. GHC's
# libraries may not link into such an executable at all, so compare with the base.
executables() {
  outcome=
  for target in "//tests/template-haskell-with-cbits:fully-static-binary" \
    "--force_pic //tests/template-haskell-with-cbits:template-haskell-with-cbits"; do
    rc=0
    bazel build $flags $target > "$RUNNER_TEMP/log" 2>&1 || rc=$?
    if [ "$rc" != 0 ]; then
      grep -E 'relocation|undefined reference|rror:' "$RUNNER_TEMP/log" | cut -c1-400 | head -8 || true
      # Tells a failed compile from a failed link of the executable.
      grep -q 'HaskellBuildBinary .*failed' "$RUNNER_TEMP/log" && rc="$rc in the compile action"
    fi
    echo "RESULT build $target $1: exit $rc"
    outcome="$outcome[$rc]"
  done
}
[ -f /usr/lib/x86_64-linux-gnu/libgmp.a ] || { sudo apt-get update -q | tail -1; sudo apt-get install -yq libgmp-dev | tail -1; }

git apply -R "$RUNNER_TEMP/fix.patch"
cd rules_haskell_tests
for check in "build $example|cannot find -lfoo" \
  "test --test_output=errors //tests/template-haskell-with-cbits:compile-has-cc-linker-flags|The compile action lacks"; do
  command=${check%%|*}
  rc=0
  bazel ${command%% *} $flags ${command#* } > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -30 "$RUNNER_TEMP/log" | cut -c1-600
  if [ "$rc" != 0 ] && grep -q -- "${check#*|}" "$RUNNER_TEMP/log"; then
    result "$command without the fix" "expected failure" "expected failure"
  else
    result "$command without the fix" "exit $rc" "expected failure"
  fi
done

executables "without the fix"
base=$outcome

git -C .. apply "$RUNNER_TEMP/fix.patch"
executables "with the fix"
result "executable flags with the fix" "$outcome" "$base"

# The same fix without the filter must fail.
sed -i 's/ if flag not in \["-static", "-pie"\]//' ../haskell/private/actions/compile.bzl
git -C .. diff --stat -- haskell
executables "with all flags"
result "both executable flags break the compile action" "$outcome" "[1 in the compile action][1 in the compile action]"
rc=0
bazel test $flags --test_output=errors //tests/template-haskell-with-cbits:compile-lacks-executable-flags > "$RUNNER_TEMP/log" 2>&1 || rc=$?
grep 'The .* action' "$RUNNER_TEMP/log" | cut -c1-300 || true
result "compile-lacks-executable-flags with all flags" "exit $rc" "exit 3"
git -C .. checkout -q -- haskell
git -C .. apply "$RUNNER_TEMP/fix.patch"

rc=0
bazel build $flags $example || rc=$?
result "build $example with the fix" "exit $rc" "exit 0"
rm -r tests/th_linker_flags

rc=0
bazel test $flags --keep_going --test_output=errors //... > "$RUNNER_TEMP/log" 2>&1 || rc=$?
grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$RUNNER_TEMP/log" | sort -u | cut -c1-400 | head -80 || true
tail -30 "$RUNNER_TEMP/log" | cut -c1-400
result "all tests with the fix" "exit $rc" "exit 0"
if [ "$rc" != 0 ]; then
  # Shows which of the failures the base has too.
  git -C .. apply -R "$RUNNER_TEMP/fix.patch"
  bazel test $flags --keep_going //... > "$RUNNER_TEMP/base.log" 2>&1 || true
  grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$RUNNER_TEMP/base.log" | sort -u | cut -c1-400 | sed 's/^/base: /' | head -80 || true
fi
bazel shutdown
exit $status
