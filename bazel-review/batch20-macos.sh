# The checkout is rules_swift. rules_zig is cloned next to it, so that both need one runner.
scripts=$(cd "$(dirname "$0")" && pwd)
status=0
bash "$scripts/swift-clang-runtimes.sh" || { status=1; echo "RESULT rules_swift: FAILED"; }
git clone --quiet https://github.com/hermeticbuild/rules_zig ../rules_zig &&
  cd ../rules_zig &&
  git checkout --quiet b239ccb119272a7f0aaff9e4e14bdd7abed30095 &&
  bash "$scripts/zig-macos-binary-bytes.sh" || { status=1; echo "RESULT rules_zig: FAILED"; }
exit $status
