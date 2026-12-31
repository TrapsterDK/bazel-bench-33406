# The docs of ri are not inputs of Ruby actions, and `bazel run @ruby//:ri` still shows them.
source "$(dirname "$0")/nodraft/common.sh"
if [[ $RUNNER_OS == Windows ]]; then
  # JRuby has one archive for all platforms, with ri docs.
  use ruby-ri-docs-test
  cd examples/gem
  echo jruby-10.1.2.0 >.ruby-version
  must_fail 'files with ri docs' b test --test_output=errors //:ruby_files_check_test
  # JRuby's ri looks in share/ri/4.0.0, but the archive has share/ri/3.4.0: it never shows docs.
  must_fail 'Nothing known about' b run @ruby//:ri -- -T 'Array#pack'
  use ruby-ri-docs-test ruby-ri-docs-fix
  cd examples/gem
  echo jruby-10.1.2.0 >.ruby-version
  must_pass b test --test_output=errors //:ruby_files_check_test
  must_fail 'Nothing known about' b run @ruby//:ri -- -T 'Array#pack'
  must_pass b test --test_output=errors ...
  result "JRuby" "ri finds no docs with or without the change, ri docs left out, all tests of examples/gem passed"
  # rules_ruby installs RubyInstaller without its component "rdoc", so there are no docs to leave out.
  use ruby-ri-docs-test ruby-ri-docs-fix
  cd examples/gem
  echo 4.0.7 >.ruby-version
  must_pass b test --test_output=errors ...
  external=$(b info output_base 2>/dev/null | tr -d '\r')/external
  ls -d "$external"/*/dist/bin/ruby.exe
  if ls -d "$external"/*/dist/share/ri; then echo "WRONG: RubyInstaller has ri docs"; exit 1; fi
  result "RubyInstaller" "no ri docs, all tests of examples/gem passed"
  exit
fi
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
# Runs ri from a copy of its runfiles without links, as in an image. In the output tree, Ruby can
# follow the links to its own directory and find the docs there.
copied_ri() {
  on with build @ruby//:ri || return
  local exe copy=$HOME/copied-ri
  exe=$(on with cquery --output=starlark --starlark:expr='target.files_to_run.executable.path' @ruby//:ri 2>/dev/null)
  rm -rf "$copy"
  mkdir "$copy"
  cp -L "$exe" "$copy/ri" && cp -RL "$exe.runfiles" "$copy/ri.runfiles" || return
  rm -f "$copy/ri.runfiles/MANIFEST"
  (cd "$copy" && env -u RUNFILES_DIR -u RUNFILES_MANIFEST_FILE HOME="$copy" ./ri -T 'Array#pack')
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

rounds=9 faster=0
times_without='' times_with=''
timed() {
  local begin
  begin=$(now)
  must_pass on "$1" test --nocache_test_results --runs_per_test=20 --local_test_jobs=1 //spec:add
  local took=$(( $(now) - begin ))
  if [[ $1 == with ]]; then times_with+=" $took"; else times_without+=" $took"; fi
  printf -v "last_$1" %s "$took"
}
for (( round = 0; round < rounds; round++ )); do
  if (( round % 2 )); then timed with; timed without; else timed without; timed with; fi
  result "round $((round + 1)), 20 runs of //spec:add" "${last_without} ms without the change, ${last_with} ms with it"
  if (( last_with < last_without )); then faster=$((faster + 1)); fi
done
result "20 runs of //spec:add without the change" "median $(median "$times_without") ms, all:$times_without"
result "20 runs of //spec:add with the change" "median $(median "$times_with") ms, all:$times_with"

# By chance alone, 8 of 9 rounds are faster in 2% of the runs.
result "rounds that were faster with the change" "$faster of $rounds"
(( faster >= rounds - 1 )) || { echo "WRONG: no clear gain in time"; exit 1; }

must_pass on with test --test_output=errors ...
result "all tests of examples/gem" "passed"
must_pass copied_ri
grep -q 'pack(template' "$log" || { cat "$log"; echo "WRONG: no docs"; exit 1; }
template=$root/ruby/private/download/BUILD.tpl
perl -pi -e 's|if file in \["dist/bin/ri", "dist/bin/irb", "dist/bin/jirb"\]|if False|' "$template"
grep -q 'if False' "$template"
must_fail 'Nothing known about' copied_ri
result "docs of a copied ri" "shown, and gone without the new data"
if [[ $RUNNER_OS == Linux ]]; then
  use ruby-ri-docs-test ruby-ri-docs-fix
  must_pass b run :buildifier.check
  must_pass b test --ignore_dev_dependency --test_output=errors //ruby/tests:all
  result "buildifier and //ruby/tests" "passed"
fi
