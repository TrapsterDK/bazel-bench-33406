source "$(dirname "$0")/ruby/common.sh"

show() { echo "--- $*"; "$@" 2>&1 | head -n "${lines:-40}" || true; echo "exit ${PIPESTATUS[0]}"; }

use windows-launcher-runfiles
cd examples/gem
echo 4.0.7 >.ruby-version
sed -i '2a exec 2>\&1; set -x; env | grep -E "^(RUNFILES|TEST_TMPDIR|PATH|COMSPEC|PATHEXT|SYSTEMROOT)" || true' launcher_env_check.sh
sed -i 's/^sum=.*/launcher="$PWD\/${1##*\/}"; tree=$RUNFILES_DIR; sed -i "s,^@echo off,@echo on," "$launcher"; RUNFILES_DIR="$RUNFILES_DIR\/." "$launcher" 1 2 | tail -n 80; exit 1/' launcher_env_check.sh
cat launcher_env_check.sh
b test --test_output=errors //:launcher_env_check_test 2>&1 | grep -v 'Fetching\|Analyzing\|Loading' | cut -c1-400 | tail -n 250 || true

tree=$(cygpath -m "$PWD")/bazel-bin/launcher_env_check_test.exe.runfiles
ls "$tree"
for bin in "$tree"/*ruby+ruby/dist/bin; do
  real=$(b info output_base 2>/dev/null)/external/rules_ruby++ruby+ruby/dist/bin
  lines=80 show ls -la "$bin"
  lines=15 show ls -la "$bin/ruby_builtin_dlls"
  lines=80 show ls -la "$real"
  lines=40 show ls -la "$real/ruby_builtin_dlls"
  show "$real/ruby.exe" -v
  show "$bin/ruby.exe" -v
  show env PATH="$(cygpath -u "$real/ruby_builtin_dlls"):$PATH" "$bin/ruby.exe" -v
  show env PATH="$(cygpath -u "$bin/ruby_builtin_dlls"):$PATH" "$bin/ruby.exe" -v
  show env PATH="$(cygpath -u "$real"):$PATH" "$bin/ruby.exe" -v
  show cmd.exe /c "$(cygpath -w "$bin/ruby.exe") -v & call echo code %^errorlevel%"
  show cmd.exe /c "fsutil reparsepoint query $(cygpath -w "$bin/ruby.exe")"
done
