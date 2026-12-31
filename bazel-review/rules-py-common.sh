# Sourced by the rules-py scripts. NAME is the prefix of the two patches:
# NAME.test.patch (the test only) and NAME.fix.patch (the rest of the commit).
# With USE_BAZEL_VERSION=9.x it uses the flags of the Bazel 9 jobs of this repository.
set -u
patches=../bench/bazel-review
log=$RUNNER_TEMP/bazel.log
startup=()
flags=(--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --lockfile_mode=error --keep_going --test_output=errors)
tags=-skip-on-bazel8
if [ "${USE_BAZEL_VERSION:-}" = 9.x ]; then
  flags+=(--lockfile_mode=update)
  tags=-skip-on-bazel9
fi
if [ "$RUNNER_OS" = Windows ]; then
  # The flags of the Windows job of this repository.
  startup=(--output_user_root=C:/b --output_base=C:/b/o --windows_enable_symlinks)
  flags+=(--enable_runfiles --experimental_output_paths=off "--@rules_py//py:type_check=false"
    "--extra_toolchains=@@rules_cc++cc_configure_extension+local_config_cc_toolchains//:cc-toolchain-x64_windows")
  tags+=,-skip-on-windows
fi
flags+=("--test_tag_filters=$tags")
status=0

bazel_test() { # DIRECTORY TARGET...
  local dir=$1
  shift
  rc=0
  (cd "$dir" && bazel ${startup[@]+"${startup[@]}"} test "${flags[@]}" -- "$@") > "$log" 2>&1 || rc=$?
  grep -E '^ERROR|^FAIL|FAILED|NO STATUS|no such|AssertionError|^E  |Executed|Expected|tests? pass' "$log" | cut -c1-400 | sort -u | tail -40
}

must_pass() { # DIRECTORY TARGET...
  bazel_test "$@"
  echo "RESULT with the fix, $*: exit $rc (want 0)"
  if [ "$rc" != 0 ]; then status=1; tail -60 "$log" | cut -c1-600; fi
}

must_fail() { # REASON DIRECTORY TARGET...: fails, with REASON in the log
  local reason=$1
  shift
  bazel_test "$@"
  if [ "$rc" != 0 ] && grep -Eq -- "$reason" "$log"; then
    echo "RESULT test only, $*: exit $rc with the expected error (want that)"
  else
    echo "RESULT test only, $*: exit $rc, expected error not found (want a failure with: $reason)"
    status=1
    tail -60 "$log" | cut -c1-600
  fi
}

finish() {
  # Bazel 9 may update the lock files, as in the jobs of this repository.
  if [ "${USE_BAZEL_VERSION:-}" != 9.x ] && ! git diff --exit-code --stat -- '*MODULE.bazel.lock'; then status=1; echo "RESULT a lock file changed"; fi
  exit "$status"
}

git log -1 --format='base %H'
bazel --version
git apply "$patches/$NAME.test.patch" || exit 1
