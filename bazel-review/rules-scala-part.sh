# Sourced after $change is set: prepares one part of the tests of that change.
. ../bench/bazel-review/test-then-fix.sh
# The nested builds of the tests fill the disk of the runner.
sudo rm -rf /usr/local/lib/android /usr/share/dotnet /opt/ghc

# Shows the reason if the machine runs out of memory or disk.
usage() {
  echo "USAGE $(free -m | awk 'NR == 2 { print "memory used " $3 " MB, available " $7 " MB" }'), disk $(df -h / | awk 'NR == 2 { print $4 " free" }')"
  ps -eo rss=,args= --sort=-rss | awk 'NR <= 3 { print substr($0, 1, 120) }'
}
usage
while sleep 60 > /dev/null 2>&1; do usage; done &
monitor=$!
trap 'code=$?; kill $monitor || true; usage; [ "$code" = 0 ] || echo "ERROR: exit code $code"' EXIT

apply_change() {
  git apply "$patches/$change-test.patch" "$patches/$change-fix.patch"
}

reproducibility() {
  apply_change
  run test --test_output=errors //test/reproducibility:build_is_identical_test
  echo "RESULT $change, reproducibility: passed"
}
