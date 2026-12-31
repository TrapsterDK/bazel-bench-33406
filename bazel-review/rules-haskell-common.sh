# Sourced by the other rules-haskell-* scripts of this batch. Call `setup <patch>` in the checkout.
status=0
startup=
result() { echo "RESULT $1: $2"; [ "$2" = "$3" ] || status=1; }

setup() {
  temp=$RUNNER_TEMP
  patch=$(realpath "../bench/bazel-review/$1.patch")
  case $(uname) in
    Linux) config=linux-bindist ;;
    Darwin) config=macos-bindist ;;
    *) config=windows-bindist
      startup=--output_user_root=C:/_bzl
      temp=$(cygpath -m "$temp")
      patch=$(cygpath -m "$patch") ;;
  esac
  flags="--config=$config --enable_bzlmod --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
  git apply "$patch"
  git diff -- haskell > "$temp/fix.patch"
  [ -s "$temp/fix.patch" ]
  git apply -R "$temp/fix.patch"
  cd rules_haskell_tests
}
with_fix() { git -C .. apply "$temp/fix.patch"; }
without_fix() { git -C .. apply -R "$temp/fix.patch"; }

run_bazel() {
  rc=0
  bazel $startup "$@" > "$temp/log" 2>&1 || rc=$?
}

# must_fail <what> <text in the log> <bazel arguments>
must_fail() {
  local what=$1 text=$2
  shift 2
  run_bazel "$@"
  grep -E -- "$text" "$temp/log" | cut -c1-500 | head -5 || true
  if [ "$rc" != 0 ] && grep -qE -- "$text" "$temp/log"; then
    result "$what" "expected failure" "expected failure"
  else
    tail -40 "$temp/log" | cut -c1-600
    result "$what" "exit $rc without the expected text" "expected failure"
  fi
}

# must_pass <what> <bazel arguments>
must_pass() {
  local what=$1
  shift
  run_bazel "$@"
  [ "$rc" = 0 ] || tail -60 "$temp/log" | cut -c1-600
  result "$what" "exit $rc" "exit 0"
}

failures() { grep -E '^(ERROR|FAIL|FAILED|TIMEOUT)|(FAILED|TIMEOUT|NO STATUS) ' "$temp/log" | sort -u | cut -c1-400 | sed "s/^/$1: /" | head -60 || true; }

# Runs the tests with the fix, and when one fails also without it. Windows only gets a part of them.
all_tests() {
  local targets="//..."
  [ "$config" != windows-bindist ] || targets="$*"
  run_bazel test $flags --keep_going --test_output=errors $targets
  failures fix
  tail -30 "$temp/log" | cut -c1-400
  local count
  count=$(sed -nE 's/^Executed ([0-9]+) out of ([0-9]+) tests?.*/\2/p' "$temp/log" | tail -1)
  result "tests with the fix ($targets), ${count:-0} tests" "exit $rc" "exit 0"
  if [ "${count:-0}" = 0 ]; then result "number of tests" 0 "more than 0"; fi
  if [ "$rc" != 0 ]; then
    without_fix
    run_bazel test $flags --keep_going $targets
    failures base
    echo "RESULT the same tests without the fix (the new test must fail here): exit $rc"
  fi
}

finish() {
  bazel $startup shutdown
  exit $status
}
