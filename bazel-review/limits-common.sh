# Sourced by limits-*.sh: runs tests of bazelbuild/bazel#33899 with one of its fixes removed.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
git apply "$D/limits-head.patch" && git add -A &&
  git -c user.name=bench -c user.email=bench@localhost commit -qm head || exit 1
results=$PWD/../results.txt
: > "$results"
# check LABEL EXPECTED_EXIT ARGS: runs the tests and records which test methods failed.
check() {
  local label=$1 expected=$2
  shift 2
  tests --flaky_test_attempts=1 --test_sharding_strategy=disabled --test_summary=detailed "$@" > out.log 2>&1
  local code=$? failed ok=BAD
  [ "$code" = "$expected" ] && ok=good
  [ "$code" = 0 ] || [ "$code" = 3 ] || tail -60 out.log
  failed=$(grep -oE '^([0-9]+\) [A-Za-z0-9_]+\(|(FAIL|ERROR): test[A-Za-z0-9_]+ )' out.log |
    sed -E 's/^[0-9]+\) |^(FAIL|ERROR): //; s/[( ]+$//' | sort -u | tr '\n' ' ')
  echo "RESULT $label exit=$code expected=$expected $ok failed: $failed" | tee -a "$results"
  [ "$code" != 0 ] || grep -E '^(OK \(|Ran )|PASSED in|Executed' out.log
}
# without NAME ARGS: the tests have to fail once limits-mutate.py removed the fix.
without() {
  local name=$1
  shift
  python3 "$D/limits-mutate.py" "$name" || { echo "RESULT $name BAD not applied" | tee -a "$results"; return; }
  check "$name" 3 "$@"
  git checkout -q -- src/main
}
finish() {
  echo "==== all results"
  cat "$results"
  ! grep -q ' BAD' "$results"
}
