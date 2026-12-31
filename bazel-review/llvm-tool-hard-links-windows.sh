. "$(dirname "${BASH_SOURCE[0]}")/llvm-tool-hard-links-common.sh"

external="C:/b/external/+llvm_toolchain_minimal+llvm-toolchain-minimal-windows-amd64"
major="$(sed -n 's/^LLVM_VERSION = "\([0-9]*\)\..*/\1/p' MODULE.bazel)"
names=(llvm "clang-$major" $(sed -n '/^TOOLCHAIN_BINARIES = \[/,/^\]/s/^    "\(.*\)",$/\1/p' tools/defs.bzl))

# expect WHAT LINKS: llvm.exe has this many names, and every tool exists.
expect() {
  local links name missing=""
  for name in "${names[@]}"; do [[ -f "$external/bin/$name.exe" ]] || missing="$missing $name"; done
  links="$(fsutil hardlink list "$(cygpath -w "$external/bin/llvm.exe")" | grep -ci '\\bin\\.*\.exe' || true)"
  if [[ -z "$missing" && "$links" == "$2" ]]; then
    result "$1" "llvm.exe has $links names, ${#names[@]} tools, $(du -sm "$external/bin" | cut -f1) MB"
  else
    wrong "$1" "llvm.exe has $links names, expected $2; missing:$missing"
  fi
}

echo "=== released archive, with symlinks"
b fetch --repo=@llvm-toolchain-minimal-windows-amd64
expect "tools fetched without the fix" 1

echo "=== the same llvm.exe packed with the fix"
apply_fix
mkdir repack
cp "$external/bin/llvm.exe" repack/llvm.exe
touch repack/stub.h
cat > repack/BUILD.bazel <<'EOF'
load("@tar.bzl", "tar")

exports_files(["llvm.exe", "stub.h"], visibility = ["//visibility:public"])

tar(
    name = "tools",
    srcs = [
        "llvm.exe",
        "@llvm-project//compiler-rt:asan_ignorelist",
        "@llvm-project//compiler-rt:msan_ignorelist",
    ],
    mtree = "//prebuilt/llvm:windows_llvm_release_bins_mtree",
)
EOF
stub_llvm
b build --check_visibility=false //repack:tools
archive="$(cygpath -m "$RUNNER_TEMP")/tools.tar"
cp bazel-bin/repack/tools.tar "$archive"
git checkout -q -- prebuilt/llvm
rm -rf repack
python - "$archive" <<'EOF'
import hashlib, json, pathlib, sys

archive = pathlib.Path(sys.argv[1])
path = pathlib.Path("extensions/llvm_toolchain_minimal_index.json")
index = json.loads(path.read_text())
release = index["latest_by_llvm_version"][index["default_prebuilt_llvm_version"]]
index["releases"][release]["windows-amd64"] = {
    "url": archive.as_uri(),
    "sha256": hashlib.sha256(archive.read_bytes()).hexdigest(),
}
path.write_text(json.dumps(index, indent=2) + "\n")
EOF
b fetch --repo=@llvm-toolchain-minimal-windows-amd64
expect "tools fetched with the fix" "${#names[@]}"

# version NAME TEXT: the tool runs under this name and says what it is.
version() {
  local output
  output="$("$external/bin/$1.exe" --version 2>&1)" || { echo "$output"; return 1; }
  echo "$output"
  grep -q "$2" <<<"$output"
}
must_pass "clang++ --version" version clang++ 'clang version'
must_pass "ld.lld --version" version ld.lld '^LLD '
must_pass "llvm-ar --version" version llvm-ar 'LLVM version'
must_pass "compile, link and run a C program" b test --test_output=errors //tests/main_in_dep:main_in_dep_test
finish
