source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
j=//src/test/java/com/google/devtools/build/lib
git apply "$P/outerr.patch" || exit 1
git apply "$P/idle.patch" || exit 1
for i in 1 2 3; do
  timed "with-pool-$i" $j/concurrent:ConcurrentTests --test_filter=WorkStealingThreadPoolExecutorTest
done
timed with-outerr $j/util/io:io_tests --test_filter=FileOutErrTest
git checkout -q HEAD -- src/main
git status --short
timed without-outerr $j/util/io:io_tests --test_filter=FileOutErrTest
