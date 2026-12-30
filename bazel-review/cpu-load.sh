D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$D/../bazel-win/common.sh"
bz build -c opt //src:bazel || exit 1
cp bazel-bin/src/bazel "$HOME/bazel-master"
git apply "$D/cpu-load.patch" || exit 1
bz build -c opt //src:bazel || exit 1
cp bazel-bin/src/bazel "$HOME/bazel-fixed"
bz shutdown
sha256sum "$HOME"/bazel-{master,fixed}
bash "$D/cpu-load-workload.sh" "$HOME/bazel-fixed" "$HOME/bazel-master" 5
