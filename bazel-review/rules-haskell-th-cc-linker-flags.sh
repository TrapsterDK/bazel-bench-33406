# Checks that GHC gets the library directories of the cc toolchain when it links modules for
# Template Haskell. Without the fix it must not find a library that is only there. A splice must
# also work with a sanitizer in the linker flags, as it does without the fix.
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

haskell_library(
    name = "plain",
    testonly = True,
    srcs = ["C.hs", "D.hs"],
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
cat > "$package/C.hs" <<'HS'
module C where

import Language.Haskell.TH

answer :: Q Exp
answer = litE (integerL 42)
HS
cat > "$package/D.hs" <<'HS'
{-# LANGUAGE TemplateHaskell #-}

module D where

import C

d :: Int
d = $(answer)
HS
example="--repo_env=BAZEL_LINKOPTS=-lstdc++:-lm:-L$lib //tests/th_linker_flags:lib"

# Builds a splice that loads a module of the same library, with a sanitizer in the linker flags.
sanitizer() {
  rc=0
  bazel build $flags --repo_env=BAZEL_LINKOPTS=-lstdc++:-lm:-fsanitize=address //tests/th_linker_flags:plain > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -12 "$RUNNER_TEMP/log" | cut -c1-600
  # Tells a failed compile from another failure.
  if grep -q 'HaskellBuildLibrary .*failed' "$RUNNER_TEMP/log"; then rc="$rc in the compile action"; fi
  result "splice with -fsanitize=address $1" "exit $rc" "exit $2"
}

git apply -R "$RUNNER_TEMP/fix.patch"
cd rules_haskell_tests
for check in "build $example|cannot find -lfoo" \
  "test --test_output=errors //tests/template-haskell-with-cbits:compile-library-directories|Expected.*-optl-L/library/directory"; do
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

sanitizer "without the fix" 0

git -C .. apply "$RUNNER_TEMP/fix.patch"
sanitizer "with the fix" 0

# Without the filter for library directories the splice and the new test must fail.
sed -i 's/_library_directory_flags(cc.linker_flags)/cc.linker_flags/' ../haskell/private/actions/compile.bzl
grep -n 'args.add_all(cc.linker_flags, ' ../haskell/private/actions/compile.bzl
sanitizer "with all flags" "1 in the compile action"
rc=0
bazel test $flags --test_output=errors //tests/template-haskell-with-cbits:compile-library-directories > "$RUNNER_TEMP/log" 2>&1 || rc=$?
grep 'Expected' "$RUNNER_TEMP/log" | cut -c1-300 || true
result "compile-library-directories with all flags" "exit $rc" "exit 3"
git -C .. checkout -q -- haskell
git -C .. apply "$RUNNER_TEMP/fix.patch"

rc=0
bazel build $flags $example || rc=$?
result "build $example with the fix" "exit $rc" "exit 0"
rc=0
bazel build $flags "--repo_env=BAZEL_LINKOPTS=-lstdc++:-lm:-L:$lib" //tests/th_linker_flags:lib || rc=$?
result "build with -L and the directory as two flags" "exit $rc" "exit 0"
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
