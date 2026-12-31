# Builds a real native sdist with a C++ toolchain that supports path mapping.
# Without the patch the build must not find the archive it links; with it, it must pass.
# The toolchain is the llvm module the repository already uses, with the
# documented tag on its cc_tool targets: first on the archiver only, then on all.
set -eu
patch=$(realpath ../bench/bazel-review/rules-py-cc-layer-path-mapping.patch)
target=//uv/private/pep517_whl/tests/native_dep:whl
llvm=$RUNNER_TEMP/llvm
mkdir -p "$llvm"
curl -fsSL --retry 5 https://github.com/hermeticbuild/hermetic-llvm/releases/download/v0.8.3/hermetic-llvm-v0.8.3.tar.gz |
  tar xz -C "$llvm" --strip-components=1
defs=$llvm/toolchain/llvm/llvm.bzl
cp "$defs" "$RUNNER_TEMP/llvm.bzl"

flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --lockfile_mode=off --override_module=llvm=$llvm --experimental_output_paths=strip"
status=0
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }
build() {
  rc=0
  bazel build $flags --subcommands=pretty_print --verbose_failures "$target" > "$RUNNER_TEMP/log" 2>&1 || rc=$?
  # The command of the sdist build shows whether its paths were mapped.
  grep -A60 'PySdistNativeBuild\|Native source compiling' "$RUNNER_TEMP/log" | cut -c1-400 | tail -90 || true
  tail -30 "$RUNNER_TEMP/log" | cut -c1-1000
}

for tools in llvm-ar all; do
  cp "$RUNNER_TEMP/llvm.bzl" "$defs"
  if [ "$tools" = all ]; then
    sed -i 's/^    cc_tool($/&\n        tags = ["supports-path-mapping"],/' "$defs"
  else
    sed -i 's/^        name = "llvm-ar",$/&\n        tags = ["supports-path-mapping"],/' "$defs"
  fi
  echo "tools with the tag ($tools): $(grep -c supports-path-mapping "$defs")"

  build
  if [ "$rc" != 0 ] && grep -q '[Nn]o such file.*libdep\.a\|libdep\.a.*[Nn]o such file\|cannot open.*libdep\.a' "$RUNNER_TEMP/log"; then
    result "$tools, without the patch" "libdep.a not found" "libdep.a not found"
  else
    result "$tools, without the patch" "exit $rc, no missing libdep.a" "libdep.a not found"
  fi

  git apply "$patch"
  build
  result "$tools, with the patch" "exit $rc" "exit 0"
  git apply -R "$patch"
done

git apply "$patch"
rc=0
bazel test --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --keep_going //uv/private/pep517_whl/... || rc=$?
result "//uv/private/pep517_whl/... with the patch" "exit $rc" "exit 0"
exit $status
