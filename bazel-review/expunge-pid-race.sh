source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
rounds=${ROUNDS:-40}
watcher=src/main/java/com/google/devtools/build/lib/server/PidFileWatcher.java
mkdir -p ../work/ws
work=$(cygpath -m "$PWD/../work")
touch "$work/ws/MODULE.bazel"
(cd "$work" && "$JAVA_HOME/bin/java" "$D/OpenDelete.java") || exit 1

build() {
  git checkout -q -- src || exit 1
  [ "$1" = without-fix ] || git apply "$D/expunge-pid-fix.patch" || exit 1
  # The watcher reads all the time instead of every 3 seconds, so that the race shows up.
  sed -i 's/3, 3, TimeUnit\.SECONDS/3, 3, TimeUnit.MICROSECONDS/' "$watcher"
  grep -q 'TimeUnit\.MICROSECONDS' "$watcher" || exit 1
  echo "VARIANT $1: $(git diff --shortstat)"
  bz build -c opt //src:bazel > "$work/build-$1.log" 2>&1 || { tail -100 "$work/build-$1.log"; exit 1; }
  cp -L "$(bz info -c opt bazel-bin 2>/dev/null | tr -d '\r')/src/bazel" "$work/$1.exe" || exit 1
}

expunge() {
  local label=$1 ok=0 pid_file=0 other=0 no_server=0 i code pid log=$work/expunge.log
  for i in $(seq "$rounds"); do
    run=("$work/$label.exe" --ignore_all_rc_files --output_user_root=C:/r "--output_base=C:/o/$label-$i")
    pid=$(cd "$work/ws" && "${run[@]}" info --noannounce_rc server_pid 2> "$log" | tr -d '\r')
    if ! [[ $pid =~ ^[0-9]+$ ]]; then
      no_server=$((no_server + 1))
      tail -5 "$log"
      continue
    fi
    (cd "$work/ws" && "${run[@]}" clean --expunge --color=no --curses=no) > "$log" 2>&1
    code=$?
    if [ "$code" -eq 0 ]; then
      ok=$((ok + 1))
      continue
    fi
    if [ "$code" -eq 36 ] && grep -q 'server\.pid\.txt (Permission denied)' "$log"; then
      pid_file=$((pid_file + 1))
    else
      other=$((other + 1))
    fi
    echo "$label round $i exit=$code: $(grep -E 'ERROR|FATAL|denied' "$log" | tr -d '\r' | head -3)"
    taskkill /F /PID "$pid" > /dev/null 2>&1
  done
  echo "RESULT $label: rounds=$rounds ok=$ok pid_file_denied=$pid_file other_failures=$other no_server=$no_server"
  counts=("$ok" "$pid_file")
}

build without-fix
build with-fix
bz shutdown
expunge without-fix
before=("${counts[@]}")
expunge with-fix
after=("${counts[@]}")
if [ "${before[1]}" -gt 0 ] && [ "${after[0]}" -eq "$rounds" ]; then
  echo "RESULT race shown and fixed"
else
  echo "RESULT race not shown or not fixed"
  exit 1
fi
