# file_test must pass with the change. With the old file.cc, exactly the tests of the change must fail.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review/running-exe-links
git apply "$D/change-and-tests.patch" || exit 1
ok=1
run() {
  tests --test_output=all //src/test/native/windows:file_test > out.log 2>&1
  code=$?
  cat out.log
  grep -E '^\[  (PASSED|FAILED)  \]|^\[==========\]' out.log | tr -d '\r' | sort -u | sed "s/^/RESULT $1: /"
  echo "RESULT $1: exit=$code"
}
run new
[ $code = 0 ] && grep -qE '^\[       OK \] .*TestCanDeleteOtherHardLinkOfRunningProgram' out.log || ok=0
git show HEAD:src/main/native/windows/file.cc > src/main/native/windows/file.cc
run old
failed=$(grep -E '^\[  FAILED  \] [A-Za-z]+\.' out.log | tr -d '\r' | sed -E 's/.*\.([A-Za-z]+).*/\1/' | sort -u | tr '\n' ' ')
echo "RESULT old fails: $failed"
want="TestCanDeleteOtherHardLinkOfMappedFile TestCanDeleteOtherHardLinkOfRunningProgram TestDeletingReadOnlyHardLinkKeepsOtherLinksReadOnly "
[ $code = 3 ] && [ "$failed" = "$want" ] || ok=0
if [ $ok = 1 ]; then echo "RESULT as expected"; else echo "RESULT NOT as expected"; exit 1; fi
