# The other examples with the bundle changes; on Windows with the one for its script too.
source "$(dirname "$0")/nodraft/common.sh"
patches_with=(ruby-463 ruby-output-base-test ruby-output-base-fix ruby-windows-logs-test ruby-windows-logs-fix)
# example <directory> <ruby or ''> <bazel arguments>: with the changes, and if that fails also without them.
example() {
  local dir=$1 ruby=$2 name side
  shift 2
  name="$dir, Ruby ${ruby:-of the example}: bazel $*"
  for side in with without; do
    if [[ $side == with ]]; then use "${patches_with[@]}"; else use ruby-463; fi
    cd "examples/$dir"
    [[ -z $ruby ]] || echo "$ruby" >.ruby-version
    if b "$@" >"$log" 2>&1; then
      tail -n 6 "$log"
      result "$name" "passes $side the changes"
      [[ $side == with ]] || failed=1
      return
    fi
    tail -n 80 "$log"
    result "$name" "FAILS $side the changes"
  done
  failed=1
}
failed=0
