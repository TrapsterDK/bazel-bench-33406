source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
target=//src/test/py/bazel:launcher_test
apply() {
  case $1 in
    both) variant sharing shards ;;
    *) variant "$1" ;;
  esac
}
bz build "$target" || exit 1
timed warmup $target
round=1
for order in "master sharing shards both" "both shards sharing master" "sharing both master shards"; do
  for v in $order; do
    apply $v
    timed "$v-$round" $target
  done
  round=$((round + 1))
done
grep -h '^RESULT' out.log || true
