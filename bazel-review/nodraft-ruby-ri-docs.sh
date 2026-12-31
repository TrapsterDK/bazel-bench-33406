# The docs of ri are not inputs of Ruby actions, and `bazel run @ruby//:ri` still shows them.
source "$(dirname "$0")/nodraft/common.sh"
# Two checkouts with their own output bases, so that a change of side does not fetch Ruby again.
without=$(dirname "$root")/without
git worktree add --force --detach "$without" HEAD
git -C "$without" apply "$patches/ruby-ri-docs-test.patch"
use ruby-ri-docs-test ruby-ri-docs-fix
echo 4.0.7 | tee examples/gem/.ruby-version >"$without/examples/gem/.ruby-version"

on() {
  if [[ $1 == with ]]; then cd "$root/examples/gem"; shift; b "$@"; else cd "$without/examples/gem"; shift; other "$@"; fi
}
shows_docs() { on "$1" run @ruby//:ri -- -T 'Array#pack' | grep 'pack(template'; }
runfiles() {
  local dir=$root
  [[ $1 == with ]] || dir=$without
  find -L "$dir"/examples/gem/bazel-bin/lib/gem/add-numbers*.runfiles -type f | wc -l | tr -d ' '
}
now() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }
median() { tr ' ' '\n' <<<"$1" | grep . | sort -n | sed -n "$(( (rounds + 1) / 2 ))p"; }

must_fail 'files with ri docs' on without test --test_output=errors //:ruby_files_check_test
must_pass on with test --test_output=errors //:ruby_files_check_test
for side in without with; do
  must_pass shows_docs $side
  result "$side the change, files of the toolchain" "$(on $side cquery --output=files @ruby//:files 2>/dev/null | wc -l | tr -d ' ')"
  must_pass on $side build //lib/gem:add-numbers
  result "$side the change, runfiles of //lib/gem:add-numbers" "$(runfiles $side)"
  must_pass on $side test //spec:add
done

rounds=7
times_without='' times_with=''
timed() {
  local begin
  begin=$(now)
  must_pass on "$1" test --nocache_test_results --runs_per_test=20 --local_test_jobs=1 //spec:add
  local took=$(( $(now) - begin ))
  if [[ $1 == with ]]; then times_with+=" $took"; else times_without+=" $took"; fi
}
for (( round = 0; round < rounds; round++ )); do
  if (( round % 2 )); then timed with; timed without; else timed without; timed with; fi
done
result "20 runs of //spec:add without the change" "median $(median "$times_without") ms, all:$times_without"
result "20 runs of //spec:add with the change" "median $(median "$times_with") ms, all:$times_with"

must_pass on with test --test_output=errors ...
result "all tests of examples/gem" "passed"
if [[ $RUNNER_OS == Linux ]]; then
  use ruby-ri-docs-test ruby-ri-docs-fix
  must_pass b run :buildifier.check
  must_pass b test --ignore_dev_dependency --test_output=errors //ruby/tests:all
  result "buildifier and //ruby/tests" "passed"
fi
