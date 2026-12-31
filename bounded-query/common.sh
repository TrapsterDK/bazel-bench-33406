set -euo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$D/../bazel-win/common.sh"
apply_fix() {
  git checkout -q -- .
  git apply --index "$D/fix.patch"
  # The tree of the commit under test.
  [ "$(git write-tree)" = b3474fdbd7a7a6c0bc14fb38eec8e8027e18f665 ] || { echo "the patched tree differs from the commit"; exit 1; }
}
