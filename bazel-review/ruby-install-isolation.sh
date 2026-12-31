source "$(dirname "$0")/ruby/common.sh"
export LC_ALL=C

# Each workspace has its own output base and fetches Ruby itself.
new() {
  mkdir -p "D:/w/$1"
  cat >"D:/w/$1/MODULE.bazel" <<EOF
bazel_dep(name = "rules_ruby", version = "0.0.0")
local_path_override(module_name = "rules_ruby", path = "$(cygpath -m "$root")")
ruby = use_extension("@rules_ruby//ruby:extensions.bzl", "ruby")
ruby.toolchain(name = "ruby", portable_ruby = True, version = "$ruby")
use_repo(ruby, "ruby", "ruby_toolchains")
register_toolchains("@ruby_toolchains//:all")
EOF
  cat >"D:/w/$1/.bazelrc" <<'EOF'
startup --windows_enable_symlinks
build --enable_runfiles --java_runtime_version=remotejdk_21 --tool_java_runtime_version=remotejdk_21
common --incompatible_autoload_externally= --lockfile_mode=off
EOF
  cp "$root/.bazelversion" "D:/w/$1"
  echo 'puts ARGV.sum(&:to_i)' >"D:/w/$1/sum.rb"
  cat >"D:/w/$1/BUILD" <<'EOF'
load("@rules_ruby//ruby:defs.bzl", "rb_binary")
rb_binary(name = "sum", main = "sum.rb", srcs = ["sum.rb"])
EOF
}
w() { local name=$1; shift; (cd "D:/w/$name" && bazel "--output_base=D:/o/$name" "$@"); }
dist() { echo "D:/o/$1/external/"rules_ruby*ruby_x86_64_windows/dist; }

files() { (cd "$1" && find . -path ./msys64 -prune -o -type f -print | sort); }
fetch() {
  new "$1"
  local start=$SECONDS
  must_pass w "$1" build //:sum
  echo "RESULT info: first build in $1 with the Ruby fetch took $((SECONDS - start)) s"
  files "$(dist "$1")" >"/tmp/$1.files"
  [[ $(wc -l <"/tmp/$1.files") -gt 1000 ]] || { echo "WRONG: few files in $(dist "$1")"; exit 1; }
  must_pass runs "$(dist "$1")"
}
runs() { [[ "$("$1/bin/ruby.exe" -e 'puts RUBY_VERSION' | tr -d '\r')" == "$ruby" ]] || { echo "Ruby does not run"; return 1; }; }
# Has the Ruby in directory $2 all files of the list $1?
intact() {
  local lost
  lost=$(comm -23 "/tmp/$1.files" <(files "$2"))
  [[ -n "$lost" ]] || { runs "$2"; return; }
  echo "lost $(wc -l <<<"$lost") of $(wc -l <"/tmp/$1.files") files"
  grep -xF ./bin/ruby.exe <<<"$lost"
  return 1
}
sum_is_3() { [[ "$(w "$1" run //:sum -- 1 2 | tr -d '\r')" == 3 ]] || { echo "did not print 3"; return 1; }; }

key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\RubyInstaller-*'
menu="$(cygpath -u "$APPDATA")/Microsoft/Windows/Start Menu/Programs"
registered() { powershell -NoProfile -Command "(Get-ItemProperty '$key').UninstallString"; }
shortcuts() {
  powershell -NoProfile -Command "Get-ChildItem '$(cygpath -w "$menu")' -Filter 'Ruby*' -Recurse -Include *.lnk |
    ForEach-Object { \$_.Name + ' opens ' + (New-Object -ComObject WScript.Shell).CreateShortcut(\$_.FullName).TargetPath }"
}
# What Windows shows of the installed Ruby: the installed app and the Start menu.
entry() {
  powershell -NoProfile -Command "Get-ItemProperty '$key' | Select-Object * -ExcludeProperty PS*Path, PSDrive, PSProvider | Format-List | Out-String -Width 400"
  shortcuts
}
same_entry() { diff /tmp/entry <(entry); }
no_entry() { [[ -z "$(entry | tr -d '\r\n')" ]] || { entry; return 1; }; }
forget_ruby() {
  powershell -NoProfile -Command "if (Test-Path '$key') { Remove-Item -Recurse -ErrorAction Stop '$key' }"
  rm -rf "$menu"/Ruby*
  no_entry || { echo "WRONG: a Ruby is still registered"; exit 1; }
}

# Reports what Bazel does with a repository whose files are gone.
build_again() {
  local status=0 found=missing
  [[ ! -e "$(dist "$1")/bin/ruby.exe" ]] || { echo "WRONG: ruby.exe of $1 is not gone"; exit 1; }
  w "$1" build //:sum >"$log" 2>&1 || status=$?
  tail -n 25 "$log"
  [[ ! -e "$(dist "$1")/bin/ruby.exe" ]] || found="back, so Bazel fetched again"
  echo "RESULT info: $2: build exit $status, ruby.exe is $found"
}

# The user installs Ruby $2 in D:/$1.
own() {
  local name=$1 version=$2
  curl -sSfL -o "$(cygpath -m "/tmp/$name.exe")" \
    "https://github.com/oneclick/rubyinstaller2/releases/download/RubyInstaller-$version-1/rubyinstaller-$version-1-x64.exe"
  "/tmp/$name.exe" /currentuser "/dir=D:\\$name" /tasks=nomodpath,noassocfiles /verysilent
  files "D:/$name" >"/tmp/$name.files"
  [[ $(wc -l <"/tmp/$name.files") -gt 1000 ]] || { echo "WRONG: few files in D:/$name"; exit 1; }
  registered | grep -iF "D:\\$name\\" || { echo "WRONG: D:/$name is not registered"; exit 1; }
  entry >/tmp/entry
  cat /tmp/entry
  grep -F "opens D:\\$name\\" /tmp/entry || { echo "WRONG: D:/$name is not in the Start menu"; exit 1; }
}
gem_install() { "$1/bin/gem.cmd" install racc -v 1.8.1 --platform=ruby --no-document; }
# The Makefile of a gem has /D/o/... as the path of the headers. MSYS2 has to convert it for gcc, and
# the workflow turns that off.
native_gem() (
  unset MSYS_NO_PATHCONV MSYS2_ARG_CONV_EXCL
  gem_install "$1"
)
headers() { grep '^./include/' "/tmp/$1.files"; }
same_headers() { headers "$1" | grep '/ruby\.h$' && diff <(headers "$1") <(headers "$2"); }
gcc() { "$1/bin/ridk.cmd" exec gcc --version; }
no_uninstaller() { ! ls "$1"/unins*.exe; }

bazel --version
ruby=4.0.7
forget_ruby
use
own own1 "$ruby"
must_pass runs D:/own1
fetch base1
must_fail '^lost [0-9]+ of|^./bin/ruby.exe' intact own1 D:/own1
must_fail 'Ruby does not run' runs D:/own1
must_fail 'opens D:.o.base1' same_entry
echo "=== base, but the first Ruby is not registered any more"
forget_ruby
fetch base2
must_pass intact base1 "$(dist base1)"
echo "=== base"
registered
w base2 shutdown
fetch base3
must_fail '^lost [0-9]+ of|^./bin/ruby.exe' intact base2 "$(dist base2)"
must_fail 'Ruby does not run' runs "$(dist base2)"
must_pass gcc "$(dist base3)"
must_fail 'ruby.h: No such file or directory' gem_install "$(dist base3)"
must_pass native_gem "$(dist base3)"
build_again base2 "files lost while no server ran"
for name in base1 base2 base3; do w "$name" clean --expunge; done
forget_ruby

use windows-install-isolation
fetch fix1
must_pass no_uninstaller "$(dist fix1)"
registered
fetch fix2
must_pass intact fix1 "$(dist fix1)"
must_pass sum_is_3 fix1
must_pass sum_is_3 fix2
must_pass gcc "$(dist fix2)"
must_pass same_headers base3 fix2
echo "RESULT info: all files, base and fix: $(diff /tmp/base3.files /tmp/fix2.files | grep '^[<>]' | head -20 | tr '\n' ' ')"
must_pass native_gem "$(dist fix2)"
echo "=== the user installs the same version afterwards"
own own2 "$ruby"
must_pass runs D:/own2
must_pass intact fix1 "$(dist fix1)"
must_pass intact fix2 "$(dist fix2)"
echo "=== not fixed: a fetch still uninstalls the Ruby of the user"
fetch fix3
must_fail '^lost [0-9]+ of|^./bin/ruby.exe' intact own2 D:/own2
must_pass intact fix1 "$(dist fix1)"
must_pass intact fix2 "$(dist fix2)"
for name in fix1 fix2 fix3; do w "$name" clean --expunge; done
forget_ruby

# Ruby 3.0 and older use MINGW64 instead of UCRT64.
ruby=3.0.7
use
fetch oldbase1
must_pass native_gem "$(dist oldbase1)"
fetch oldbase2
must_fail '^lost [0-9]+ of|^./bin/ruby.exe' intact oldbase1 "$(dist oldbase1)"
for name in oldbase1 oldbase2; do w "$name" clean --expunge; done
forget_ruby
use windows-install-isolation
fetch oldfix1
must_pass same_headers oldbase1 oldfix1
must_pass native_gem "$(dist oldfix1)"
fetch oldfix2
must_pass intact oldfix1 "$(dist oldfix1)"
must_pass sum_is_3 oldfix1
must_pass sum_is_3 oldfix2
must_pass native_gem "$(dist oldfix2)"
