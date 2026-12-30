set -eu
bazel test --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors --keep_going \
  //src/test/java/com/google/devtools/build/lib/worker:WorkerTests \
  //src/test/java/com/google/devtools/build/lib/actions:ActionsTests \
  //src/test/java/com/google/devtools/build/lib/sandbox:SmallTests
