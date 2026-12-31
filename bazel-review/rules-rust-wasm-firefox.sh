# Sourced. rust_wasm_bindgen_test with a real Firefox 136.0, on the base and with the two fixes:
#   args: the arguments of geckodriver are escaped
#   home: Firefox gets a home directory it can use
# `runner` is bb (the runner of this checkout) or hb (the one of hermeticbuild/rules_rust, which has
# the same interface but no module with browser tests of its own).
# `part` selects the checks on Windows, which has one row for each: bat, exe or rest.
set -eu
export USE_BAZEL_VERSION=9.1.0
bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
startup="--nohome_rc"
temp="$RUNNER_TEMP"
case "$RUNNER_OS" in
  Windows)
    bench="$(cygpath -m "$bench")"
    temp="$(cygpath -m "$temp")"
    startup="$startup --output_base=C:/b"
    ;;
  Linux) bash extensions/wasm_bindgen/test/bazelci_unix_setup.sh > "$temp/setup.log" 2>&1 || { tail "$temp/setup.log"; exit 1; } ;;
esac
flags="--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60"
log="$temp/log"
source_file=extensions/wasm_bindgen/private/wasm_bindgen_test_runner.rs
firefox_build=extensions/wasm_bindgen/private/webdrivers/firefox/BUILD.firefox.bazel
status=0
wrong() { echo "RESULT WRONG $1"; status=1; }

b() {
  local command="$1"
  shift
  (cd extensions/wasm_bindgen && bazel $startup "$command" $flags "$@")
}

tests=""
for kind in bundler web deno nomodules nodejs; do
  tests="$tests //test:hello_world_${kind}_wasm_bindgen_test"
done
total=5
# The runner of hb doesn't stage runfiles yet.
if [ "$runner" = bb ]; then tests="$tests //test/runfiles:runfiles_lib_data_wasm_test"; total=6; fi

# use [FIX...]: the runner without fixes, then these fixes.
use() {
  git reset -q --hard
  git clean -qfd -e firefox_exe
  [ "$runner" = bb ] || cp "$bench/rules-rust-wasm-firefox-hb-runner.rs" "$source_file"
  local fix
  for fix in "$@"; do git apply "$bench/rules-rust-wasm-firefox-$runner-$fix.patch"; done
  if [ "${firefox_exe:-no}" = yes ]; then
    sed -i 's|"@firefox_local//:firefox",$|"@@//firefox_exe:firefox.exe",|' "$firefox_build"
    grep -q '"@@//firefox_exe:firefox.exe"' "$firefox_build"
  fi
}

# browser_tests NAME BROWSER: sets rc and passed.
browser_tests() {
  rc=0
  b test --test_browser="$2" --keep_going --test_output=errors --test_timeout=180 \
    --nocache_test_results --local_test_jobs=1 $tests > "$log" 2>&1 || rc=$?
  passed=$(grep -cE '^//.* PASSED' "$log" || true)
  echo "--- $1"
  tail -n 90 "$log" | cut -c1-600
  echo "RESULT $1: exit $rc, $passed of $total tests passed"
}

passes() {
  browser_tests "$@"
  { [ "$rc" = 0 ] && [ "$passed" = "$total" ]; } || wrong "$1: should pass"
}

# fails NAME BROWSER [TEXT]: the build works, and all tests fail, with this text in a log.
fails() {
  browser_tests "$1" "$2"
  { [ "$rc" = 3 ] && [ "$passed" = 0 ]; } || wrong "$1: all tests should fail"
  [ -z "${3:-}" ] || grep -q -- "$3" "$log" || wrong "$1: '$3' is not in the log"
}

# The same tests must still pass with Chrome if they do on the base.
chrome() {
  use
  browser_tests "chrome, base" chrome
  local before="$passed"
  use args home
  browser_tests "chrome, args and home" chrome
  [ "$passed" -ge "$before" ] || wrong "chrome: fewer tests pass with the fixes"
}

unit_test() {
  [ "$runner" = bb ] || return 0
  use args
  rc=0
  b test --test_output=all //private:wasm_bindgen_test_runner_test > "$log" 2>&1 || rc=$?
  tail -n 30 "$log" | cut -c1-600
  if [ "$rc" = 0 ] && grep -q '^test result: ok. 1 passed' "$log"; then
    echo "RESULT unit test of args: passes"
  else
    wrong "unit test of args: exit $rc"
  fi
  # The old way to join the arguments must fail the test.
  git show HEAD:"$source_file" | grep -q 'args.join(" ").trim().to_string()'
  sed 's/if c\.is_whitespace() ||.*{$/if false {/' "$source_file" > "$temp/runner.rs"
  grep -q 'if false {' "$temp/runner.rs"
  cp "$temp/runner.rs" "$source_file"
  rc=0
  b test --test_output=errors //private:wasm_bindgen_test_runner_test > "$log" 2>&1 || rc=$?
  tail -n 20 "$log" | cut -c1-600
  if [ "$rc" = 3 ] && grep -q 'escapes_what_a_shell_would_change' "$log"; then
    echo "RESULT unit test without escapes: fails as expected"
  else
    wrong "unit test without escapes: exit $rc"
  fi
}

finish() {
  use
  bazel $startup shutdown || true
  exit "$status"
}

install_firefox() {
  # The hash is from SHA256SUMS of the release.
  local setup="$temp/firefox-setup"
  # The installer contains a setup.exe too, so it can't be unpacked next to itself.
  local files="$temp/firefox-files"
  mkdir "$setup"
  curl -fsSL --retry 5 -o "$setup/setup.exe" \
    'https://ftp.mozilla.org/pub/firefox/releases/136.0/win64/en-US/Firefox%20Setup%20136.0.exe'
  (cd "$setup" && echo '901ad0b5b2415194a92aff386dc1a463138c4ca7a9f596aae3cf53c5e5bdc8ff *setup.exe' | sha256sum -c -)
  7z x -y -bso0 "-o$files" "$setup/setup.exe"
  mv "$files/core" C:/firefox
  [ -f C:/firefox/firefox.exe ]
  cp -r C:/firefox extensions/wasm_bindgen/firefox_exe
  echo 'exports_files(["firefox.exe"])' > extensions/wasm_bindgen/firefox_exe/BUILD.bazel
  export FIREFOX_BINARY='C:\firefox\firefox.exe'
}

# geckodriver gets a --profile-root without backslashes.
lost="Unable to write to temporary directory"

windows_bat() {
  # As the module does it on Windows: firefox.bat calls FIREFOX_BINARY. Only shown, because the
  # batch file can have faults of its own.
  use
  fails "firefox.bat, base" firefox "$lost"
  use args home
  browser_tests "firefox.bat, args and home" firefox
}

windows_exe() {
  # firefox.exe itself, where each fix must be needed.
  firefox_exe=yes
  use
  fails "firefox.exe, base" firefox "$lost"
  use home
  fails "firefox.exe, only home" firefox "$lost"
  use args
  fails "firefox.exe, only args" firefox
  if grep -q -- "$lost" "$log"; then wrong "only args: geckodriver still rejects the profile root"; fi
  use args home
  passes "firefox.exe, args and home" firefox
  # wasm-bindgen before 0.2.102 only splits at white space, so geckodriver gets each `\` twice.
  # Escape twice to give it the same arguments with the version pinned here.
  use args home
  sed -E 's/(profile_root|browser)\.display\(\)\)\);/\1.display().to_string().replace("\\\\", "\\\\\\\\")));/' \
    "$source_file" > "$temp/runner.rs"
  [ "$(grep -c 'display().to_string().replace' "$temp/runner.rs")" = 2 ]
  cp "$temp/runner.rs" "$source_file"
  passes "firefox.exe, args and home, arguments as before 0.2.102" firefox
  firefox_exe=no
}

# cfprefsd writes preferences late: make it write what it still holds.
flush_preferences() {
  killall cfprefsd 2> /dev/null || true
  sleep 5
}

# start_home: files in the real home directory count from now on. The preferences of Firefox are
# removed, because cfprefsd doesn't write a value again that is already there. Only for a runner
# that is thrown away.
start_home() {
  [ "${RUNNER_ENVIRONMENT:-}" = github-hosted ]
  flush_preferences
  defaults delete org.mozilla.firefox 2> /dev/null || true
  flush_preferences
  rm -f "$HOME/Library/Preferences/org.mozilla.firefox.plist"
  touch "$temp/marker"
  sleep 2
}

# Files of Firefox in the real home directory of the user, newer than the marker. Bazel's own
# cache is there too, with the Firefox it downloaded and the home directories of the tests.
real_home() {
  flush_preferences
  find "$HOME/Library" -path "$HOME/Library/Caches/bazel" -prune -o \
    -newer "$temp/marker" -ipath '*firefox*' -print 2> /dev/null | head -n 5 || true
}

# show_home NAME: sets files, and shows which preferences Firefox wrote.
show_home() {
  files=$(real_home)
  echo "RESULT $1: files of Firefox in the real home directory: ${files:-none}"
  echo "RESULT $1: preferences: $(defaults read org.mozilla.firefox 2>&1 | tr '\n' ' ')"
}

macos() {
  local fixes files
  # The base comes last, so that nothing it leaves behind counts for the fixes.
  for fixes in home "args home"; do
    use $fixes
    start_home
    passes "$fixes" firefox
    show_home "$fixes"
    # The preferences are expected: Firefox sets some through NSUserDefaults, and CFFIXED_USER_HOME
    # doesn't seem to change where macOS puts them. Any other file is a fault.
    case "$files" in
      "" | "$HOME/Library/Preferences/org.mozilla.firefox.plist") ;;
      *) wrong "$fixes: Firefox still writes to the real home directory" ;;
    esac
  done
  use
  start_home
  browser_tests "base" firefox
  show_home "base"
  if [ "$passed" = "$total" ] && [ -z "$files" ]; then wrong "base: the fault does not show"; fi
}

linux() {
  local fixes
  for fixes in "" args home "args home"; do
    use $fixes
    passes "${fixes:-base}" firefox
  done
  # The module as its own CI tests it.
  [ "$runner" = bb ] || return 0
  rc=0
  b test --config=rustfmt --config=clippy --keep_going //... > "$log" 2>&1 || rc=$?
  tail -n 40 "$log" | cut -c1-600
  echo "RESULT //... with both fixes, rustfmt and clippy: exit $rc"
  [ "$rc" = 0 ] || status=1
}

case "$RUNNER_OS" in
  Windows)
    case "$part" in
      bat | exe) install_firefox; "windows_$part" ;;
      rest) ;;
      *) echo "unknown part $part"; exit 1 ;;
    esac
    [ "$part" = rest ] || finish
    ;;
  macOS) macos ;;
  Linux) linux ;;
esac
unit_test
chrome
finish
