# The new cases of RegexUtilTest have to fail without the change. With it, that test and the tests
# of the code that uses the predicates have to pass, and each class has to run some tests.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
tests=src/test/java/com/google/devtools
regex_util=//$tests/build/lib/util/regex:RegexUtilTest
allocation=alternativesWithLiterals_matchedWithoutRegexEngine
failed=0

result() {
  echo "RESULT $*"
  [[ $1 == ok ]] || failed=1
}

# usage: run TARGET CLASS, which leaves the reports of the class in xml
run() {
  local dir
  dir=$(bz info bazel-testlogs 2>/dev/null)/$(echo "${1#//}" | tr : /)
  rm -rf "$dir"
  bz test --cache_test_results=no --test_output=errors --test_filter="$2" "$1" > out.log 2>&1 < /dev/null
  code=$?
  cat out.log
  xml=$(find "$dir" -name test.xml -exec cat {} + 2>/dev/null)
  count=$(grep -cE "<testcase [^>]*classname=[\"'][^\"']*$2[\"']" <<< "$xml")
}

git apply "$P/../bazel-review/regex-groups-test.patch" || exit 1
run "$regex_util" RegexUtilTest
failures=$(grep -E "^[0-9]+\) " out.log | sort -u)
others=$(grep -cv "$allocation" <<< "$failures")
if [ "$code" = 3 ] && [ "$(grep -c "$allocation" <<< "$failures")" = 2 ] && [ "$others" = 0 ]; then
  result ok "base fails only the 2 new cases of $allocation, tests=$count"
else
  result BAD "base exit=$code tests=$count failures: $failures"
fi

git apply "$P/../bazel-review/regex-groups-fix.patch" || exit 1
while read -r target class; do
  run "$target" "$class"
  if [ "$code" = 0 ] && [ "$count" -gt 0 ]; then
    result ok "change $class passed, tests=$count"
  else
    result BAD "change $class exit=$code tests=$count"
  fi
done <<END
$regex_util RegexUtilTest
//$tests/build/lib/remote:RemoteTests RemoteOutputCheckerTest
//$tests/common/options:AllTests RegexPatternConverterTest
//$tests/build/lib/exec/local:AllowedLocalActionsTest AllowedLocalActionsTest
END
echo "RESULT failed=$failed"
exit "$failed"
