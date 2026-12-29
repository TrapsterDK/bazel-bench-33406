source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
target=//src/test/py/bazel:bazel_windows_symlinks_test
bz build "$target" || exit 1
timed warmup $target
round=1
for order in "master sharing" "sharing master" "master sharing"; do
  for v in $order; do
    variant $v
    timed "$v-$round" $target
  done
  round=$((round + 1))
done
