source "$(dirname "$0")/ruby/common.sh"

show() {
  echo "--- $*"
  set +eo pipefail
  "$@" >"$log" 2>&1
  local code=$?
  set -eo pipefail
  head -n 60 "$log"
  echo "exit $code"
}

use windows-launcher-runfiles
cd examples/gem
echo 4.0.7 >.ruby-version
b test //:launcher_env_check_test >"$log" 2>&1 || tail -n 5 "$log"
export PATH=/usr/bin:/c/Windows:/c/Windows/System32
base=D:/b/execroot/_main/bazel-out/x64_windows-fastbuild/bin
tree=$base/launcher_env_check_test.exe.runfiles
ruby=rules_ruby++ruby+ruby_x86_64_windows/dist/bin
real=D:/b/external/$ruby
bin=$tree/$ruby

show ls -la "$bin"
show ls -la "$bin/ruby_builtin_dlls"
show ls -la "$real"
show ls -la "$real/ruby_builtin_dlls"
show cat "$real/bundle.bat" "$real/bundle.cmd"
show "$real/ruby.exe" -v
show "$bin/ruby.exe" -v
show env PATH="$(cygpath -u "$bin/ruby_builtin_dlls"):$PATH" "$bin/ruby.exe" -v
show env PATH="$(cygpath -u "$bin"):$PATH" "$bin/ruby.exe" -v
show env PATH="$(cygpath -u "$real/ruby_builtin_dlls"):$PATH" "$bin/ruby.exe" -v
cp -r "$real" D:/copied
show D:/copied/ruby.exe -v
for link in ruby.exe x64-ucrt-ruby400.dll ruby_builtin_dlls; do
  rm -rf D:/part && cp -r "$real" D:/part && rm -rf "D:/part/$link"
  cp -rP "$bin/$link" "D:/part/$link" || true
  show ls -la "D:/part/$link"
  echo "=== only $link is a link"
  show D:/part/ruby.exe -v
done

launcher() {
  mkdir -p D:/launch
  cp "$base/lib/gem/add-numbers.cmd" D:/launch/
  # Insert the line of the candidate after the one that finds Ruby.
  [[ -z ${1:-} ]] || awk -v line="$1" '{ print } /^call :rlocation .* ruby\r?$/ { print line "\r" }' \
    "$base/lib/gem/add-numbers.cmd" >D:/launch/add-numbers.cmd
  grep -A3 '^call :rlocation .* ruby' D:/launch/add-numbers.cmd
  (cd D:/launch && RUNFILES_DIR="$tree/." show ./add-numbers.cmd 1 2)
}
launcher
launcher 'for %%a in ("!ruby!") do set "PATH=%%~dparuby_builtin_dlls;!PATH!"'
launcher 'for %%a in ("!ruby!") do for /F "tokens=2 delims=[] usebackq" %%b in (`dir "%%~fa"`) do set "ruby=%%b"'
