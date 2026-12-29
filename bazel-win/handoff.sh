source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
t=//src/test/java/com/google/devtools/build/lib/concurrent:ConcurrentTests
name=execute_whileWorkersGoIdle_noTaskIsLeftBehind
git apply "$P/idle.patch" || exit 1
timed class $t --test_filter=WorkStealingThreadPoolExecutorTest
for i in 1 2 3; do timed "with-handoff-$i" $t --test_filter=$name; done
f=src/main/java/com/google/devtools/build/lib/concurrent/WorkStealingThreadPoolExecutor.java
sed -i.bak 's/task == null && remainingTasks.get() != 0/task == null/' $f && rm $f.bak
git diff --stat -- $f
for i in 1 2 3; do timed "without-handoff-$i" $t --test_filter=$name; done
