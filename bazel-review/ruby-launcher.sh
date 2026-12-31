source "$(dirname "$0")/ruby/common.sh"

from_root() {
  local launcher
  launcher="$PWD/$(b cquery --output=starlark --starlark:expr='target.files_to_run.executable.path' "$1" 2>/dev/null)"
  shift
  (cd / && "$launcher" "$@")
}
is_3() { [[ "$("$@" | tr -d '\r')" == 3 ]] || { echo "did not print 3"; return 1; }; }
prints_3() { [[ "$(from_root //lib/gem:add-numbers 1 2 | tr -d '\r')" == 3 ]] || { echo "did not print 3"; return 1; }; }

# The cause: ruby.exe itself fails when it is started through its symlink.
version() { "$1/ruby.exe" -v || { echo "ruby.exe exit $?"; return 1; }; }

# For cp in Git Bash, jruby and jruby.exe are the same file. robocopy follows
# links by default, and its exit codes below 8 mean success.
copy_tree() {
  if [[ ${RUNNER_OS:-} != Windows ]]; then cp -rL "$1" "$2"; return; fi
  local status=0
  MSYS2_ARG_CONV_EXCL='*' robocopy "$(cygpath -aw "$1")" "$(cygpath -aw "$2")" \
    /E /A-:R /R:1 /W:1 /NFL /NDL /NJH /NP || status=$?
  [[ $status -lt 8 ]] || { echo "WRONG: robocopy exit $status"; exit 1; }
  local bin
  for bin in "$1"/*/dist/bin; do
    [[ "$(ls "$bin" | sort)" == "$(ls "$2/${bin#"$1"/}" | sort)" ]] || { echo "WRONG: files are missing in the copy"; exit 1; }
  done
}

# The launcher and its runfiles, moved to a machine without the paths in the manifest.
copy() {
  rm -rf "$moved"
  mkdir -p "$moved"
  cp -L "bazel-bin/lib/gem/$launcher" "$moved"
  copy_tree "bazel-bin/lib/gem/$launcher.runfiles" "$moved/$launcher.runfiles"
  if [[ -f "$moved/$launcher.runfiles/MANIFEST" ]]; then
    sed -i.bak 's| .*| C:/other machine/missing|' "$moved/$launcher.runfiles/MANIFEST"
    sed -n 1,2p "$moved/$launcher.runfiles/MANIFEST"
  fi
}
run_copy() { (cd / && env -u RUNFILES_DIR -u RUNFILES_MANIFEST_FILE "$moved/$launcher" 1 2); }

# A workspace with a space in its path and, as by default on Windows, no runfiles tree.
space_workspace() {
  mkdir -p "$app"
  cat >"$app/MODULE.bazel" <<EOF
bazel_dep(name = "rules_ruby", version = "0.0.0")
local_path_override(module_name = "rules_ruby", path = "$(cygpath -m "$root")")
ruby = use_extension("@rules_ruby//ruby:extensions.bzl", "ruby")
ruby.toolchain(name = "ruby", portable_ruby = True, version = "$ruby")
use_repo(ruby, "ruby", "ruby_toolchains")
register_toolchains("@ruby_toolchains//:all")
EOF
  cat >"$app/.bazelrc" <<'EOF'
startup --windows_enable_symlinks
build --java_runtime_version=remotejdk_21 --tool_java_runtime_version=remotejdk_21
common --incompatible_autoload_externally=
EOF
  cp "$root/.bazelversion" "$app"
  echo 'puts ARGV.sum(&:to_i)' >"$app/sum.rb"
  cat >"$app/BUILD" <<'EOF'
load("@rules_ruby//ruby:defs.bzl", "rb_binary")
rb_binary(name = "sum", main = "sum.rb", srcs = ["sum.rb"])
EOF
}
a() { (cd "$app" && bazel --output_base=D:/app "$@"); }
# RubyInstaller first uninstalls the Ruby of the same x.y version that this key
# names, so a fetch for one output base empties dist/bin in the other.
forget_ruby() {
  [[ $ruby != jruby* ]] || return 0
  powershell -NoProfile -Command \
    "Remove-Item -Recurse -Verbose -ErrorAction Stop 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\RubyInstaller-*'"
}
app_bin() {
  forget_ruby
  a build //:sum
  forget_ruby
  bin=$(a info bazel-bin 2>/dev/null | tr -d '\r')
  [[ ! -e "$bin/sum.cmd.runfiles/_main/sum.rb" ]] || { echo "WRONG: there is a runfiles tree"; exit 1; }
  grep sum.rb "$bin/sum.cmd.runfiles_manifest" || grep sum.rb "$bin/sum.cmd.runfiles/MANIFEST"
}
app_here() { (cd "$app" && "$bin/sum.cmd" 1 2); }
app_from_root() { (cd / && "$bin/sum.cmd" 1 2); }

launcher=add-numbers.sh
moved=/tmp/moved
if [[ $RUNNER_OS == Windows ]]; then
  launcher=add-numbers.cmd
  moved=D:/moved
  app="D:/my projects/app"
fi

for ruby in ${rubies:-4.0.7 jruby-10.1.2.0}; do
  use windows-launcher-runfiles.test
  cd examples/gem
  echo "$ruby" >.ruby-version
  if [[ $RUNNER_OS == Windows ]]; then
    must_fail 'Manifest file .* does not exist' b test --test_output=errors //:launcher_env_check_test
    must_pass b build //lib/gem:add-numbers
    must_fail 'did not print 3' prints_3
    copy
    must_fail 'did not print 3' is_3 run_copy
    space_workspace
    app_bin
    must_pass is_3 app_here
    must_fail 'did not print 3' is_3 app_from_root

    echo "=== the previous version of the change"
    use windows-launcher-runfiles.before
    app_bin
    must_fail 'did not print 3' is_3 app_here
    cd examples/gem
    echo "$ruby" >.ruby-version
    must_fail 'launcher_env_check_test .*FAILED' b test --test_output=errors //:launcher_env_check_test
    must_pass b build //lib/gem:add-numbers
    copy
    must_fail 'did not print 3' is_3 run_copy
  fi

  use windows-launcher-runfiles
  cd examples/gem
  echo "$ruby" >.ruby-version
  must_pass b test --test_output=errors //:launcher_env_check_test
  if [[ $RUNNER_OS == Windows && $ruby != jruby* ]]; then
    dist=rules_ruby++ruby+ruby_x86_64_windows/dist/bin
    must_fail 'ruby.exe exit' version "$PWD/bazel-bin/launcher_env_check_test.exe.runfiles/$dist"
    must_pass version "D:/b/external/$dist"
  fi
  must_pass b build //lib/gem:add-numbers @bundle//bin:rake
  must_pass prints_3
  if [[ $RUNNER_OS == Windows ]]; then
    copy
    must_pass is_3 run_copy
    app_bin
    must_pass is_3 app_here
    must_pass is_3 app_from_root
    a shutdown
  fi
  must_pass from_root @bundle//bin:rake --version
  must_pass b run //lib/gem:add-numbers 2
  must_pass b coverage //spec:add //spec:plain
  must_pass grep 'SF:.*lib/gem/add.rb' bazel-testlogs/spec/add/coverage.dat
  must_pass b test --nocache_test_results --test_output=errors ...
done
