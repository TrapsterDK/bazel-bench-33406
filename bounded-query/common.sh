set -euo pipefail
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$D/../bazel-win/common.sh"
apply_fix() {
  git checkout -q -- .
  git apply --index "$D/fix.patch"
  # The tree of the commit under test.
  [ "$(git write-tree)" = f024ea713d9856e40e9ed8b4a86471b42936c02f ] || { echo "the patched tree differs from the commit"; exit 1; }
}
