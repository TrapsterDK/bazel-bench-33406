source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
t=//src/test/java/com/google/devtools/build/lib/concurrent:ConcurrentTests
name=execute_whileWorkersGoIdle_noTaskIsLeftBehind
git apply "$P/idle.patch" || exit 1
timed class $t --test_filter=WorkStealingThreadPoolExecutorTest
for i in 1 2 3; do timed "with-handoff-$i" $t --test_filter=$name; done
