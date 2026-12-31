# Checks that GHC gets its libdir by the path in the execroot. Without the fix the new tests
# must fail on paths below the output base; with it, all tests of the workspace must pass and
# each copy of a Cabal library must find the libraries of GHC. Programs in another package must
# start; with an earlier version of the fix one that does not declare containers may not.
set -eu
git apply "$(realpath ../bench/bazel-review/rules-haskell-relative-ghc-libdir.patch)"
git diff -- haskell > "$RUNNER_TEMP/fix.patch"
old_rpaths=$(realpath ../bench/bazel-review/rules-haskell-relative-ghc-libdir-old-rpaths.patch)
case $(uname) in
  Darwin) config=macos-bindist ;;
  *) config=linux-bindist ;;
esac
flags="--config=$config --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
package=//tests/haskell_cabal_ghcversion_file
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

# Uses containers through the Cabal library, which has it in no deps.
cat >> rules_haskell_tests/tests/haskell_cabal_ghcversion_file/BUILD.bazel <<'BUILD'

load("@rules_haskell//haskell:defs.bzl", "haskell_binary")

haskell_binary(
    name = "dynamic",
    srcs = ["Dynamic.hs"],
    linkstatic = False,
    deps = [
        ":base",
        ":cpp-lib",
    ],
)
BUILD
printf 'module Main where\n\nimport LibMap\n\nmain :: IO ()\nmain = print emptyMap\n' > \
  rules_haskell_tests/tests/haskell_cabal_ghcversion_file/Dynamic.hs

# Programs that need containers through a haskell_library in another package.
mkdir rules_haskell_tests/tests/foo rules_haskell_tests/tests/app
cat > rules_haskell_tests/tests/foo/BUILD.bazel <<'BUILD'
load("@rules_haskell//haskell:defs.bzl", "haskell_library")

package(
    default_testonly = 1,
    default_visibility = ["//visibility:public"],
)

haskell_library(
    name = "undeclared",
    srcs = ["Undeclared.hs"],
    deps = [
        "//tests/hackage:base",
        "//tests/haskell_cabal_ghcversion_file:cpp-lib",
    ],
)

haskell_library(
    name = "declared",
    srcs = ["Declared.hs"],
    deps = [
        "//tests/hackage:base",
        "//tests/hackage:containers",
    ],
)
BUILD
cat > rules_haskell_tests/tests/foo/Undeclared.hs <<'HS'
module Undeclared where

import LibMap

n :: Int
n = sum emptyMap
HS
cat > rules_haskell_tests/tests/foo/Declared.hs <<'HS'
module Declared where

import qualified Data.Map

n :: Int
n = Data.Map.size (Data.Map.empty :: Data.Map.Map Int Int)
HS
cat > rules_haskell_tests/tests/app/BUILD.bazel <<'BUILD'
load("@rules_haskell//haskell:defs.bzl", "haskell_binary", "haskell_test")

package(default_testonly = 1)

[
    haskell_binary(
        name = name,
        srcs = [name + "/Main.hs"],
        linkstatic = False,
        src_strip_prefix = name,
        deps = [
            "//tests/foo:" + name,
            "//tests/hackage:base",
        ],
    )
    for name in [
        "declared",
        "undeclared",
    ]
]

[
    haskell_test(
        name = name + "-test",
        srcs = [name + "/Main.hs"],
        linkstatic = False,
        src_strip_prefix = name,
        deps = [
            "//tests/foo:" + name,
            "//tests/hackage:base",
        ],
    )
    for name in [
        "declared",
        "undeclared",
    ]
]
BUILD
for name in Declared Undeclared; do
  directory=rules_haskell_tests/tests/app/$(echo $name | tr DU du)
  mkdir "$directory"
  printf 'module Main where\n\nimport %s\n\nmain :: IO ()\nmain = print n\n' $name > "$directory/Main.hs"
done
visibility='package(default_testonly = 1, default_visibility = ["//visibility:public"])'
build=rules_haskell_tests/tests/haskell_cabal_ghcversion_file/BUILD.bazel
sed "s|^package(default_testonly = 1)\$|$visibility|" "$build" > "$RUNNER_TEMP/BUILD.bazel"
cp "$RUNNER_TEMP/BUILD.bazel" "$build"
grep -q -F "$visibility" "$build"

# ldd resolves the symlinks before it expands $ORIGIN, the dynamic loader doesn't.
cat > "$RUNNER_TEMP/load.py" <<'PY'
import ctypes
import sys

missing = False
for path in sys.argv[1:]:
    try:
        ctypes.CDLL(path)
        text = "loaded"
    except OSError as error:
        text = str(error)
    # Symbols of GHC's runtime are undefined, because it is not loaded.
    if "cannot open shared object file" in text or "Library not loaded" in text:
        missing = True
    print(path, "=>", text[:400], file=sys.stderr)
print("missing libraries" if missing else "all libraries found" if sys.argv[1:] else "no library")
PY

# Runs the binary, and loads the library through each path that it has.
dynamic() {
  rc=0
  bazel run $flags "$package:dynamic" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -8 "$RUNNER_TEMP/log" | cut -c1-600
  dynamic_rc=$rc
  find -L bazel-bin/tests/haskell_cabal_ghcversion_file bazel-bin/_solib_* \
    \( -name 'libHScpp-lib*.so' -o -name 'libHScpp-lib*.dylib' \) | sort -u > "$RUNNER_TEMP/all-libs"
  : > "$RUNNER_TEMP/libs"
  # Not every runfiles tree has containers, because cpp-lib doesn't declare it. There only an
  # absolute path into the output base can find it, and the fix removes that path.
  while read -r lib; do
    tree=${lib%%.runfiles/*}.runfiles
    if [ -d "$tree" ] && [ -z "$(find -L "$tree" -name 'libHScontainers*' | head -1)" ]; then
      echo "skipped, no containers in the runfiles: $lib"
    else
      echo "$lib" >> "$RUNNER_TEMP/libs"
    fi
  done < "$RUNNER_TEMP/all-libs"
  while read -r lib; do
    if [ "$config" = macos-bindist ]; then
      otool -l "$lib" | grep -A2 LC_RPATH | grep path || echo "no rpath"
    else
      readelf -d "$lib" | grep -E 'RUNPATH|RPATH' || echo "no RUNPATH"
    fi
  done < "$RUNNER_TEMP/libs"
  libs=$(xargs python3 "$RUNNER_TEMP/load.py" < "$RUNNER_TEMP/libs")
}

# Starts the two programs, and runs them as tests. Sets "programs" to their exit codes.
programs() {
  programs=
  for name in declared undeclared; do
    rc=0
    bazel run $flags "//tests/app:$name" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
    tail -4 "$RUNNER_TEMP/log" | cut -c1-600
    if grep -q -E 'cannot open shared object file|Library not loaded' "$RUNNER_TEMP/log"; then
      rc="$rc, library not found"
    fi
    [ "$config" = macos-bindist ] || find -L bazel-bin/tests/foo -maxdepth 1 -name "*$name*.so" -exec readelf -d {} + | grep -E 'RUNPATH|containers' || true
    test_rc=0
    bazel test $flags --test_output=errors "//tests/app:$name-test" > "$RUNNER_TEMP/log" 2>&1 || test_rc=$?
    [ "$test_rc" = 0 ] || tail -20 "$RUNNER_TEMP/log" | cut -c1-600
    programs="$programs[$name: exit $rc, as a test: exit $test_rc]"
  done
  echo "RESULT programs $1: $programs"
}

git apply -R "$RUNNER_TEMP/fix.patch"
cd rules_haskell_tests
libdir_check="$package:no-resolved-libdir-path|records b'.*/external/"
[ "$config" = linux-bindist ] || libdir_check=
for check in "$libdir_check" \
  "//tests/cc_wrapper_origin_rpath/...|test_resolved_ghc_libdir_is_relative_to_origin"; do
  [ -n "$check" ] || continue
  target=${check%%|*}
  message=${check#*|}
  rc=0
  bazel test $flags --test_output=errors "$target" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -60 "$RUNNER_TEMP/log" | cut -c1-600
  if [ "$rc" = 3 ] && grep -q -- "$message" "$RUNNER_TEMP/log"; then
    result "$target without the fix" "expected failure" "expected failure"
  else
    result "$target without the fix" "exit $rc" "expected failure"
  fi
done
if [ "$config" = linux-bindist ]; then
  rc=0
  bazel test $flags -c dbg --test_output=errors "$package:no-resolved-libdir-path" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  tail -40 "$RUNNER_TEMP/log" | cut -c1-600
  if [ "$rc" = 3 ] && grep -q "Lib.p_hi records b'.*/external/" "$RUNNER_TEMP/log"; then rc="expected failure"; fi
  result "no-resolved-libdir-path with profiling without the fix" "$rc" "expected failure"
fi
dynamic
base_rc=$dynamic_rc
base_libs=$libs
echo "RESULT dynamic binary without the fix: exit $base_rc"
echo "RESULT Cabal library without the fix: $base_libs"
programs "without the fix"
base_programs=$programs

git -C .. apply "$RUNNER_TEMP/fix.patch"
if [ "$config" = linux-bindist ]; then
  # Shows whether the layouts that the earlier version left out matter. Not a condition for the fix.
  git -C .. apply "$old_rpaths"
  programs "with the earlier version of the fix"
  for target in "$package:find-ghc-libraries" //tests/cc_wrapper_origin_rpath/...; do
    rc=0
    bazel test $flags --test_output=errors "$target" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
    tail -40 "$RUNNER_TEMP/log" | cut -c1-400
    result "$target with the earlier version of the fix" "exit $rc" "exit 3"
  done
  git -C .. apply -R "$old_rpaths"
fi
rc=0
bazel test $flags --test_output=errors "$package/..." //tests/cc_wrapper_origin_rpath/... || rc=$?
result "new tests with the fix" "exit $rc" "exit 0"
if [ "$config" = linux-bindist ]; then
  # The filters of "bazel test prof" in RunTests.hs.
  filter=-requires_dynamic,-skip_profiling
  rc=0
  bazel test $flags -c dbg --build_tag_filters=$filter --test_tag_filters=$filter --test_output=errors "$package/..." || rc=$?
  result "new tests with profiling with the fix" "exit $rc" "exit 0"
  rc=0
  bazel coverage $flags --test_output=errors "$package/..." || rc=$?
  result "new tests with coverage with the fix" "exit $rc" "exit 0"
fi
dynamic
result "dynamic binary with the fix" "exit $dynamic_rc" "exit $base_rc"
result "Cabal library with the fix" "$libs" "$base_libs"
[ "$config" = macos-bindist ] || [ "$libs" = "all libraries found" ] || status=1
programs "with the fix"
result "programs with the fix" "$programs" "$base_programs"
rm -r tests/foo tests/app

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
