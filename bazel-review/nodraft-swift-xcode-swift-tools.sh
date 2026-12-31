# xcode_swift_toolchain must reject swift_tools, which it ignores; swift_toolchain must keep it.
source "$(dirname "$0")/nodraft/common.sh"
if [[ $RUNNER_OS == macOS ]]; then
  [[ ! -d /Applications/Xcode_26.2.app ]] || export DEVELOPER_DIR=/Applications/Xcode_26.2.app/Contents/Developer
  xcodebuild -version
else
  export CC=clang
fi
probe() {
  mkdir probe
  cat >probe/BUILD <<'EOF'
load("//swift/toolchains:swift_toolchain.bzl", "swift_toolchain")
load("//swift/toolchains:swift_tools.bzl", "swift_tools")
load("//swift/toolchains:xcode_swift_toolchain.bzl", "xcode_swift_toolchain")

swift_tools(
    name = "tools",
    swift_autolink_extract = "tool",
    swift_driver = "tool",
    swift_symbolgraph_extract = "tool",
)

swift_toolchain(
    name = "other",
    arch = "x86_64",
    os = "linux",
    parsed_version = "6.3",
    swift_tools = ":tools",
)

XCODE
EOF
  touch probe/tool
}
xcode() { sed -i.bak 's/^XCODE$/xcode_swift_toolchain(name = "xcode", swift_tools = ":tools")/' probe/BUILD; }
use
probe
xcode
must_pass b query //probe:xcode
! grep -n 'swift_tools' swift/toolchains/xcode_swift_toolchain.bzl || { echo "WRONG: the attribute is used"; exit 1; }
result "swift_tools of xcode_swift_toolchain without the change" "accepted, never read"
use swift-xcode-swift-tools-fix
probe
xcode
must_fail "no such attribute 'swift_tools' in 'xcode_swift_toolchain' rule" b query //probe:xcode
use swift-xcode-swift-tools-fix
probe
sed -i.bak '/^XCODE$/d' probe/BUILD
must_pass b query 'labels(swift_tools, //probe:other)'
grep -q '//probe:tools' "$log"
result "swift_tools with the change" "rejected by xcode_swift_toolchain, kept by swift_toolchain"
use swift-xcode-swift-tools-fix
if [[ $RUNNER_OS == macOS ]]; then
  must_pass b test --build_tests_only --keep_going -- //test/... -//test/hermetic_pcm:lldb_explicit_modules_test
else
  must_pass b test --build_tests_only --keep_going //test/...
fi
grep -E 'tests? pass' "$log" || { echo "WRONG: no test ran"; exit 1; }
result "//test/..." "passed"
