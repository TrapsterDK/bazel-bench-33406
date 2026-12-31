set -euo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$D/../bazel-win/common.sh"
apply_fix() {
  git checkout -q -- .
  git apply --index "$D/fix.patch"
  # The tree of the commit under test.
  [ "$(git write-tree)" = 6e6ca20677896cd38c5e781ecee3c5ccda89b800 ] || { echo "the patched tree differs from the commit"; exit 1; }
}
