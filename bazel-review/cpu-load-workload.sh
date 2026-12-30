#!/bin/bash
# usage: cpu-load-workload.sh FIXED MASTER [ROUNDS]; env: DIR (work folder)
set -u
fixed=$(realpath "$1"); master=$(realpath "$2"); bazel=$fixed; pairs=${3:-3}
DIR=${DIR:-$(mktemp -d)}; mkdir -p "$DIR/ws" "$DIR/logs"; cd "$DIR/ws" || exit 1
echo 'module(name = "load")' > MODULE.bazel
cat > spin.c <<'C'
#include <stdlib.h>
#include <time.h>
static double cpu(void) {
  struct timespec t;
  clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}
int main(int c, char **v) {
  double work = atof(v[1]), pause = .05 / (atof(v[2]) / 100) - .05;
  struct timespec p = {(long)pause, (long)((pause - (long)pause) * 1e9)};
  while (cpu() < work) {
    double s = cpu();
    while (cpu() - s < .05) {}
    if (pause > 0) nanosleep(&p, 0);
  }
  return 0;
}
C
gcc -O1 -o spin spin.c || exit 1
cat > BUILD.bazel <<'B'
[genrule(
    name = "wait_%d" % i,
    srcs = ["spin"],
    outs = ["wait_%d.out" % i],
    cmd = "$(location spin) 3 30 && echo > $@",
    tags = ["resources:cpu:1"],
) for i in range(24)]

[genrule(
    name = "one_%d" % i,
    srcs = ["spin"],
    outs = ["one_%d.out" % i],
    cmd = "$(location spin) 2 100 && echo > $@",
    tags = ["resources:cpu:1"],
) for i in range(48)]

filegroup(name = "honest", srcs = ["one_%d" % i for i in range(48)])

filegroup(name = "waits", srcs = [":honest"] + ["wait_%d" % i for i in range(24)])
B
start="--ignore_all_rc_files --output_user_root=$DIR/root --host_jvm_args=-Xmx2g"
args="--jobs=256 --color=no --curses=no --noshow_progress --lockfile_mode=off --spawn_strategy=local --genrule_strategy=local --local_resources=cpu=4 --local_resources=memory=4000"
run() {
  $bazel $start clean > /dev/null 2>&1
  $bazel $start build //:"$2" --nobuild $args > /dev/null 2>&1
  local s; s=$(date +%s.%N)
  $bazel $start build //:"$2" $args --profile="$DIR/logs/$1.gz" "${@:3}" > "$DIR/logs/$1.log" 2>&1
  local rc=$?
  echo "RESULT $1 exit=$rc wall=$(echo "$(date +%s.%N) - $s" | bc | cut -c1-5)s load=$(cut -d' ' -f1-3 /proc/loadavg)"
}
echo "MACHINE cpus=$(nproc) $(uname -r) $($bazel --version)"
$bazel $start build //:honest $args > "$DIR/logs/warm.log" 2>&1 || { tail "$DIR/logs/warm.log"; exit 1; }
for target in waits honest; do
  for i in $(seq "$pairs"); do
    run "$target-off-$i" $target
    run "$target-on-$i" $target --experimental_cpu_load_scheduling
    $bazel $start shutdown
    bazel=$master
    run "$target-master-on-$i" $target --experimental_cpu_load_scheduling
    $bazel $start shutdown
    bazel=$fixed
  done
done
$bazel $start shutdown
