# Sourced with $patch set: Gazelle's own tests with that patch. A failing step also runs without the patch.
set -u
opts="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --keep_going --test_output=errors"
patches=$(dirname "$0")
log=$PWD/../t.log
failed=0
startup=
# TestGenerateRules hard-links from the checkout to Bazel's temp folder, so both must be on the same drive.
if [ "$RUNNER_OS" = Windows ]; then startup=--output_user_root=D:/b; fi
git apply "$patches/$patch.patch" || exit 1

# run <dir> <bazel test arguments>
run() { (cd "$1" && shift && bazel $startup test $opts "$@") > "$log" 2>&1; }
check() {
  if run "$@"; then
    echo "RESULT pass ${USE_BAZEL_VERSION:-}: $*, $(grep -Ec '^(@.*)?//.* PASSED' "$log") targets"
    return
  fi
  failed=1
  tail -n 150 "$log"
  # The tests may have changed MODULE.bazel.lock, so only take the patch itself out.
  git apply -R "$patches/$patch.patch" || exit 1
  if run "$@"; then base=passes; else base="fails too"; fi
  echo "ERROR: ${USE_BAZEL_VERSION:-} $* fails, base $base"
  git apply "$patches/$patch.patch" || exit 1
}

workspace="--noenable_bzlmod --enable_workspace"
if [ "$RUNNER_OS" = Linux ]; then
  check . $workspace //cmd/gazelle:gazelle_test //config/... //internal/module/... //language/... //v2/...
  check . $workspace //internal:bazel_test
  bazel shutdown
  for v in 7.7.3 8.9.0 9.4.0; do
    export USE_BAZEL_VERSION=$v
    for dir in go_mod go_work; do
      check tests/bcr/$dir //... @test_dep//...
      (cd tests/bcr/$dir && bazel shutdown)
    done
  done
else
  check . $workspace //cmd/gazelle:gazelle_test //language/go/...
fi
[ $failed = 0 ] || exit 1
echo "RESULT all done"
