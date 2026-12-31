source "$(dirname "$0")/ruby/common.sh"

from_root() {
  local launcher
  launcher="$PWD/$(b cquery --output=starlark --starlark:expr='target.files_to_run.executable.path' "$1" 2>/dev/null)"
  shift
  (cd / && "$launcher" "$@")
}
prints_3() { [[ "$(from_root //lib/gem:add-numbers 1 2 | tr -d '\r')" == 3 ]] || { echo "did not print 3"; return 1; }; }

# The cause: ruby.exe itself fails when it is started through its symlink.
version() { "$1/ruby.exe" -v || { echo "ruby.exe exit $?"; return 1; }; }

for ruby in ${rubies:-4.0.7 jruby-10.1.2.0}; do
  use windows-launcher-runfiles.test
  cd examples/gem
  echo "$ruby" >.ruby-version
  if [[ $RUNNER_OS == Windows ]]; then
    must_fail 'Manifest file .* does not exist' b test --test_output=errors //:launcher_env_check_test
    must_pass b build //lib/gem:add-numbers
    must_fail 'did not print 3' prints_3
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
  must_pass from_root @bundle//bin:rake --version
  must_pass b run //lib/gem:add-numbers 2
  must_pass b coverage //spec:add //spec:plain
  must_pass grep 'SF:.*lib/gem/add.rb' bazel-testlogs/spec/add/coverage.dat
  must_pass b test --test_output=errors ...
done
