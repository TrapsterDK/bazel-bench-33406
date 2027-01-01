# Checks that the C file which GHC compiles when it links a binary gets the C flags of the toolchain.
# On Linux and macOS a wrapper refuses to compile a C file without -DFROM_TOOLCHAIN, a flag that the
# Bazel C++ toolchain has. There it also links the same binary twice with each kind of C flags: both must be
# equal and have no path of GHC's temporary directory, where a program with coverage writes .gcda files.
# Only dbg differs, with and without the fix. On Linux it also links with the flags of hermetic-llvm, which turn
# the default header directories off and name them again with -Xclang.
set -eu
wrapper_patch=$(realpath ../bench/bazel-review/rules-haskell-coverage-wrapper-bash-3.patch)
. ../bench/bazel-review/rules-haskell-common.sh
setup rules-haskell-link-compiler-flags
new_test=//tests/binary-simple:link-compiler-flags-test
mkdir tests/link_twice
cat > tests/link_twice/BUILD.bazel <<'BUILD'
load("@rules_haskell//haskell:defs.bzl", "haskell_binary")

haskell_binary(
    name = "program",
    testonly = True,
    srcs = ["Main.hs"],
    # These options are a string in the C file, which AddressSanitizer describes with the path of the file.
    ghcopts = ["-with-rtsopts=-A2m"],
    deps = ["//tests/hackage:base"],
)
BUILD
echo 'main = putStrLn "ok"' > tests/link_twice/Main.hs
# Without a sandbox, where GHC could have the same process ID each time. Prints what the two binaries are like.
twice() {
  local i bin out
  for i in 1 2; do
    bazel clean > /dev/null 2>&1
    touch "$temp/before"
    bazel build $flags --spawn_strategy=local "$@" //tests/link_twice:program > "$temp/log" 2>&1 || { tail -30 "$temp/log" | cut -c1-500 >&2; echo "build failed"; return; }
    bin=$(bazel info $flags "$@" bazel-bin 2> /dev/null)
    rm -f "$temp/program$i"
    cp "$bin/tests/link_twice/program" "$temp/program$i"
  done
  if cmp -s "$temp/program1" "$temp/program2"; then out=equal; else out=different; fi
  if LC_ALL=C grep -qaE '/ghc[0-9]+_(tmp_)?[0-9]+/' "$temp/program1"; then out="$out, temporary path"; fi
  if find /tmp/ "${TMPDIR:-/tmp}/" -name '*.gcno' -newer "$temp/before" 2> /dev/null | grep -q .; then out="$out, leaves .gcno"; fi
  touch "$temp/marker"
  [ "$(ASAN_OPTIONS=detect_leaks=0 "$bin/tests/link_twice/program")" = ok ] || out="$out, does not run"
  if find /tmp/ "${TMPDIR:-/tmp}/" "$RUNNER_TEMP" -name '*.gcda' -newer "$temp/marker" 2> /dev/null | grep -q .; then out="$out, writes .gcda"; fi
  echo "$out"
}
coverage="--collect_code_coverage --instrumentation_filter=//tests/link_twice"
links() {
  echo "fastbuild: $(twice); opt: $(twice -c opt); dbg: $(twice -c dbg); coverage: $(twice $coverage)$([ "$config" != linux-bindist ] || echo "; asan: $(twice --features=asan)")"
}
good="fastbuild: equal; opt: equal; dbg: different, temporary path; coverage: equal"
bad="fastbuild: equal; opt: equal; dbg: different; coverage: different"
if [ "$config" = linux-bindist ]; then
  good="$good; asan: equal"
  bad="$bad; asan: different"
fi

# Flags that the headers of GHC do not compile with. Bazel splits BAZEL_CONLYOPTS at the colons.
warnings=-Werror:-pedantic-errors:-Wconversion:-Wcast-qual:-Wp,-Werror:-Wp,-pedantic:-std=c89
warnings_gcc="--repo_env=CC=gcc --repo_env=BAZEL_CONLYOPTS=$warnings:-isystem:/usr/include"
# GHC also gives these flags to clang as the assembler, which has no use for them.
warnings_clang="--repo_env=CC=clang --repo_env=BAZEL_CONLYOPTS=$warnings:-Wno-unused-command-line-argument"
warnings_build() {
  [ "$config" != linux-bindist ] || "$1" "warnings as errors, gcc, $2" "${@:3}" build $flags $warnings_gcc //tests/binary-simple:binary-simple
  "$1" "warnings as errors, clang, $2" "${@:3}" build $flags $warnings_clang //tests/binary-simple:binary-simple
}

# hermetic-llvm on Linux, with the headers of this system. Without the pairs the C library must not be found.
no_headers=--target=x86_64-linux-gnu:-nostdlibinc:--sysroot=/dev/null:-ffile-compilation-dir=.:-Xclang:-fno-cxx-modules:-Wno-unused-command-line-argument
header=-Xclang:-internal-externc-isystem:-Xclang
# Options of which a filter could drop one part and keep the other.
pairs=-Xclang:-fdebug-compilation-dir:-Xclang:.:-Xclang:-mllvm:-Xclang:-fast-isel=0:-fdebug-compilation-dir:.
hermetic="--repo_env=CC=clang --repo_env=BAZEL_CONLYOPTS=$no_headers:$pairs:$header:/usr/include/x86_64-linux-gnu:$header:/usr/include"
hermetic_control="--repo_env=CC=clang --repo_env=BAZEL_CONLYOPTS=$no_headers"
hermetic_test() {
  [ "$config" = linux-bindist ] || return 0
  must_pass "flags of hermetic-llvm, $1" test $flags $hermetic --test_output=errors //tests/binary-simple:binary-simple
}

# A toolchain that always has ThinLTO with CFI, where all files need the same flags for CFI.
mkdir tests/link_cfi
cat > tests/link_cfi/BUILD.bazel <<'BUILD'
load("@rules_cc//cc:defs.bzl", "cc_library")
load("@rules_haskell//haskell:defs.bzl", "haskell_test")

cc_library(
    name = "dep",
    srcs = ["dep.cc"],
    copts = ["-fno-rtti"],
)

haskell_test(
    name = "cfi",
    srcs = ["Main.hs"],
    deps = [
        ":dep",
        "//tests/hackage:base",
    ],
)
BUILD
cat > tests/link_cfi/Main.hs <<'HS'
{-# LANGUAGE ForeignFunctionInterface #-}
module Main where

foreign import ccall "dep" dep :: IO Int

main :: IO ()
main = dep >>= \n -> if n == 42 then putStrLn "ok" else fail (show n)
HS
cat > tests/link_cfi/dep.cc <<'CC'
struct A { virtual long f() { return 41; } };
struct B : A { long f() override { return 42; } };
extern "C" {
long call(A *a) { return a->f(); }
long (*volatile p)(A *);
long dep(void) { B b; p = call; return p(&b); }
}
CC
cfi="--repo_env=CC=clang --repo_env=BAZEL_COPTS=-flto=thin:-fsanitize=cfi:-fvisibility=hidden:-Wno-unused-command-line-argument --repo_env=BAZEL_LINKOPTS=-fuse-ld=lld:-flto=thin:-fsanitize=cfi:-lstdc++:-lm"
cfi_test() {
  [ "$config" = linux-bindist ] || return 0
  must_pass "ThinLTO with CFI, $1" test $flags $cfi --test_output=errors //tests/link_cfi:cfi
}

# The flags that link.bzl adds, for a C and an assembler file, with unused arguments as errors. GHC gives -optc to both,
# and the rules already pass -Wno-unused-command-line-argument.
accepts() {
  local undo
  undo=$(sed -n 's/^_MAIN_FILE_FLAGS = //p' ../haskell/private/actions/link.bzl | grep -oE -- '-[^"]+' || true)
  [ "$(wc -l <<< "$undo")" -ge 3 ] || { result "flags that link.bzl adds" "not found" "found"; return; }
  printf 'int main(void) { return 0; }\n' > "$temp/a.c"
  "$2" --version | head -1
  if "$2" -Werror $undo -c "$temp/a.c" -o "$temp/a.o" && "$2" -S "$temp/a.c" -o "$temp/a.s" &&
    "$2" -Werror $undo -Wno-unused-command-line-argument -c "$temp/a.s" -o "$temp/a.o"; then
    result "$1 accepts the added flags" yes yes
  else
    result "$1 accepts the added flags" no yes
  fi
}

must_fail "new test without the fix" 'Expected.*but got.*-optc' test $flags --test_output=errors $new_test
if [ "$config" = windows-bindist ]; then
  with_fix
  must_pass "binary with the fix" test $flags --test_output=errors //tests/binary-simple:binary-simple
  ghc_clang=$(find "$(bazel $startup info $flags output_base 2> /dev/null | tr -d '\r')/external" -maxdepth 5 -path '*mingw/bin/clang.exe' 2> /dev/null | head -1)
  result "clang of GHC" "$([ -n "$ghc_clang" ] && echo found || echo missing)" found
  [ -z "$ghc_clang" ] || accepts "clang of GHC" "$ghc_clang"
  if command -v gcc > /dev/null; then accepts "gcc of MinGW" gcc; fi
else
  result "two links without the fix" "$(links)" "$good"
  must_pass "binary with the normal compiler, without the fix" build $flags //tests/binary-simple:binary-simple
  warnings_build must_pass "without the fix"
  hermetic_test "without the fix"
  cfi_test "without the fix"
  cat > "$temp/strict-cc" <<CC
#!/bin/bash
args=()
for arg; do
  if [[ \$arg == @* && -f \${arg#@} ]]; then
    while IFS= read -r line; do args+=("\$line"); done < "\${arg#@}"
  else
    args+=("\$arg")
  fi
done
all=" \${args[*]//\"/} "
if [[ \$all == *" -c "* && \$all =~ \.c\ && \$all != *" -DFROM_TOOLCHAIN "* ]]; then
  echo "strict-cc: C file compiled without the flags of the toolchain" >&2
  exit 1
fi
exec $(command -v gcc) "\$@"
CC
  chmod +x "$temp/strict-cc"
  strict="--repo_env=CC=$temp/strict-cc --repo_env=BAZEL_CONLYOPTS=-DFROM_TOOLCHAIN"
  must_fail "binary with the strict compiler, without the fix" 'strict-cc: C file' build $flags $strict //tests/binary-simple:binary-simple
  if grep -q 'HaskellLinkBinary.*failed' "$temp/log"; then where=HaskellLinkBinary; else where="another action"; fi
  result "action that failed" "$where" HaskellLinkBinary
  with_fix
  [ "$config" != linux-bindist ] || accepts gcc gcc
  accepts clang clang
  must_pass "binary with the strict compiler, with the fix" test $flags $strict --test_output=errors //tests/binary-simple:binary-simple
  warnings_build must_pass "with the fix"
  hermetic_test "with the fix"
  cfi_test "with the fix"
  if [ "$config" = linux-bindist ]; then
    grep -hE '^"?-optc' "$(bazel info $flags $cfi bazel-bin 2> /dev/null)"/tests/link_cfi/extra_args_*_HaskellLinkBinary | sed 's/^/cfi link flag /' || true
    # This must show that the case depends on the flags for CFI.
    sed -i.bak 's/"-g0"\]/"-g0", "-fno-sanitize=all"]/' ../haskell/private/actions/link.bzl
    must_fail "ThinLTO with CFI, with -fno-sanitize=all" 'inconsistent LTO Unit splitting' build $flags $cfi //tests/link_cfi:cfi
    mv ../haskell/private/actions/link.bzl.bak ../haskell/private/actions/link.bzl
  fi
  if [ "$config" = linux-bindist ]; then
    grep -hE '^"?-optc' "$(bazel info $flags $hermetic bazel-bin 2> /dev/null)"/tests/binary-simple/extra_args_*_HaskellLinkBinary | sed 's/^/link flag /' || true
    must_fail "flags of hermetic-llvm without the header directories, with the fix" "inttypes.h' file not found" build $flags $hermetic_control //tests/binary-simple:binary-simple
    if grep -q 'HaskellLinkBinary.*failed' "$temp/log"; then where=HaskellLinkBinary; else where="another action"; fi
    result "action that failed without the header directories" "$where" HaskellLinkBinary
  fi
  result "two links with the fix" "$(links)" "$good"
  grep -c fsanitize=address "$(bazel info $flags --features=asan bazel-bin 2> /dev/null)"/tests/link_twice/extra_args_* | sed 's|.*/|asan flags in |' || true
  # All flags: this must find the difference.
  sed -i.bak 's/cc.default_compiler_flags + _MAIN_FILE_FLAGS/cc.compiler_flags/' ../haskell/private/actions/link.bzl
  result "changed lines" "$(diff ../haskell/private/actions/link.bzl.bak ../haskell/private/actions/link.bzl | grep -c '^>')" 1
  result "two links with all flags" "$(links | sed 's/different[^;]*/different/g')" "$bad"
  warnings_build must_fail "with all flags" '-Werror|ISO C|C[89]9|C90'
  must_fail "new test with all flags" 'Expected.*but got.*-optc-g' test $flags --test_output=errors $new_test
  mv ../haskell/private/actions/link.bzl.bak ../haskell/private/actions/link.bzl

  # With the requested features the test must find the flag of AddressSanitizer.
  cp ../haskell/cc.bzl "$temp/cc.bzl"
  sed -i.bak 's/unsupported_features = ctx.disabled_features + \["coverage"\],/requested_features = ctx.features, &/' ../haskell/cc.bzl
  rm ../haskell/cc.bzl.bak
  must_fail "new test with the requested features" 'Expected.*but got.*-optc-fsanitize=address' test $flags --test_output=errors $new_test
  cp "$temp/cc.bzl" ../haskell/cc.bzl

  # The wrapper of the rules needs #2587 for Bash 3.2 on macOS.
  git -C .. apply "$wrapper_patch"
  must_pass "coverage with the fix" coverage $flags --keep_going --test_output=all //tests/binary-simple:binary-simple //tests/binary-custom-main:binary-custom-main //tests/library-with-sysdeps:bin //tests/two-libs:two-libs //tests/two-same-file:one //tests/two-same-file:two
  result "text and html reports" "$(grep -c 'expressions used' "$temp/log" || true) and $(grep -c 'COVERAGE REPORT BELOW' "$temp/log" || true)" "3 and 3"
  git -C .. apply -R "$wrapper_patch"
fi
rm -r tests/link_twice tests/link_cfi
must_pass "new tests with the fix" test $flags --test_output=errors $new_test
all_tests //tests/unit-tests/... //tests/binary-simple/... //tests/binary-with-lib/... //tests/binary-with-compiler-flags/... //tests/binary-with-link-flags/... //tests/library-with-cbits/... //tests/haskell_module/binary/...
finish
