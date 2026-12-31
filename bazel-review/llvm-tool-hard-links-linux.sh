. "$(dirname "${BASH_SOURCE[0]}")/llvm-tool-hard-links-common.sh"

mkdir repack
echo 'exports_files(["llvm.exe", "stub.h"], visibility = ["//visibility:public"])' > repack/BUILD.bazel
head -c 1000000 /dev/urandom > repack/llvm.exe
touch repack/stub.h
tools="$(sed -n '/^TOOLCHAIN_BINARIES = \[/,/^\]/p' tools/defs.bzl | grep -c '^    "')"
tools=$((tools + 1)) # clang-<major>

# list NAME: the entries of this release archive.
list() {
  b build "//prebuilt/llvm:$1" >&2 || return
  tar --zstd -tvf "bazel-bin/prebuilt/llvm/$1.tar.zst"
}

# expect WHAT ARCHIVE SYMLINKS HARD_LINKS
expect() {
  local entries symlinks hard_links
  if ! entries="$(list "$2")"; then
    wrong "$1" "the archive was not built or listed"
    return
  fi
  symlinks="$(grep -c '^l.* bin/.* -> llvm' <<<"$entries" || true)"
  hard_links="$(grep -c '^h.* bin/.* link to bin/llvm.exe$' <<<"$entries" || true)"
  if [[ "$symlinks $hard_links" == "$3 $4" ]]; then
    result "$1" "$symlinks symlinks, $hard_links hard links"
  else
    echo "$entries"
    wrong "$1" "$symlinks symlinks, $hard_links hard links, expected $3 and $4"
  fi
}

echo "=== base"
stub_llvm
expect "Windows archive without the fix" windows_llvm_release "$tools" 0
expect "Linux archive without the fix" llvm_release "$tools" 0
git checkout -q -- prebuilt

echo "=== fix"
apply_fix
stub_llvm
expect "Windows archive with the fix" windows_llvm_release 0 "$tools"
expect "Linux archive with the fix" llvm_release "$tools" 0
git checkout -q -- prebuilt
rm -rf repack tests/prebuilt

apply_fix
must_pass "test with the fix" b test --test_output=errors //tests/prebuilt/...
sed -i 's/ + ctx.attr.hard_links.get(dst, \[\])/ + []/' prebuilt/mtree.bzl
if b test --test_output=errors //tests/prebuilt/... > "$RUNNER_TEMP/log" 2>&1; then
  wrong "test without the hard link entries" passes
else
  rc=$?
  tail -30 "$RUNNER_TEMP/log"
  if [[ "$rc" == 3 ]]; then result "test without the hard link entries" "fails as expected"; else wrong "test without the hard link entries" "exit $rc"; fi
fi
git checkout -q -- prebuilt
rm -rf tests/prebuilt

apply_fix
must_pass "tests around the fix" b test --test_output=errors //tests/prebuilt/... //tests/main_in_dep/... //tests/module_map/...
must_pass "buildifier" b run //internal_tools:buildifier.check
finish
