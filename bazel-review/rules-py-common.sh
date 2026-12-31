# Sourced by the rules-py scripts. NAME is the prefix of the two patches:
# NAME.test.patch (the test only) and NAME.fix.patch (the rest of the commit).
set -u
patches=$(cd ../bench/bazel-review && pwd)
log=$RUNNER_TEMP/bazel.log
startup=()
flags=(--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --lockfile_mode=error --keep_going --test_output=errors)
tags=-skip-on-bazel8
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
  if ! git diff --exit-code --stat -- '*MODULE.bazel.lock'; then status=1; echo "RESULT a lock file changed"; fi
  exit "$status"
}

git log -1 --format='base %H'
git apply "$patches/$NAME.test.patch" || exit 1
