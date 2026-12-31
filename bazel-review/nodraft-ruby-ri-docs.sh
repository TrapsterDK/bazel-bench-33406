# The docs of ri are not inputs of Ruby actions, and `bazel run @ruby//:ri` still shows them.
source "$(dirname "$0")/nodraft/common.sh"
start() { use "$@"; cd examples/gem; echo 4.0.7 >.ruby-version; }
shows_docs() { b run @ruby//:ri -- -T 'Array#pack' | grep 'pack(template'; }
measure() {
  result "$1, files of the toolchain" "$(b cquery --output=files @ruby//:files 2>/dev/null | wc -l | tr -d ' ')"
  must_pass b test //spec:add
  local begin=$SECONDS
  must_pass b test --nocache_test_results --runs_per_test=20 --local_test_jobs=1 //spec:add
  result "$1, 20 runs of //spec:add" "$((SECONDS - begin)) s"
  # The runfiles tree of one binary.
  must_pass b build //lib/gem:add-numbers
  result "$1, runfiles of //lib/gem:add-numbers" "$(find -L bazel-bin/lib/gem/add-numbers*.runfiles -type f | wc -l | tr -d ' ')"
}
start ruby-ri-docs-test
must_fail 'files with ri docs' b test --test_output=errors //:ruby_files_check_test
must_pass shows_docs
measure "without the change"
start ruby-ri-docs-test ruby-ri-docs-fix
must_pass b test --test_output=errors //:ruby_files_check_test
must_pass shows_docs
measure "with the change"
must_pass b test --test_output=errors ...
result "all tests of examples/gem" "passed"
if [[ $RUNNER_OS == Linux ]]; then
  use ruby-ri-docs-test ruby-ri-docs-fix
  must_pass b run :buildifier.check
  must_pass b test --ignore_dev_dependency --test_output=errors //ruby/tests:all
  result "buildifier and //ruby/tests" "passed"
fi
