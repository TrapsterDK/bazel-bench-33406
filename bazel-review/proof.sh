# Runs the tests of a change with it, then its new test on the old source, where it must fail.
# Usage: proof <patch> <target with the new test> <new test> <text of the expected failure> <other targets...>
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
proof() {
  local patch=$1 target=$2 method=$3 expected=$4 failed=0 t logs
  shift 4
  git apply "$P/../bazel-review/$patch.patch" || exit 1
  tests "$target" "$@" > out.log 2>&1 || failed=1
  cat out.log
  for t in "$target" "$@"; do
    if grep -qE "^$t +PASSED in" out.log; then echo "RESULT $t passed"; else
      echo "RESULT $t BAD: $(grep -E "^$t +" out.log | tr -s ' ' | tr '\n' ' ')"
      failed=1
    fi
  done
  logs=$(bz info bazel-testlogs 2>/dev/null)/$(echo "${target#//}" | tr : /)
  t=$(find -L "$logs" -name test.xml -exec grep -ohE "<testcase name=.$method[^A-Za-z]" {} + | wc -l)
  echo "RESULT $method: $t cases with the change"
  [ "$t" -gt 0 ] || failed=1

  git checkout -q HEAD -- src/main
  if tests --test_filter="$method" "$target" > old.log 2>&1; then
    echo "RESULT old source BAD: $method passes"
    failed=1
  elif grep -qE "^$target +.*FAILED in" old.log && grep -qF "$expected" old.log; then
    echo "RESULT old source: $method fails as expected"
  else
    echo "RESULT old source BAD: another failure"
    failed=1
  fi
  tail -n 150 old.log | cut -c1-300
  echo "RESULT exit=$failed"
  exit "$failed"
}
