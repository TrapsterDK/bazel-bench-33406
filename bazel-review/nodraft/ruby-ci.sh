# The steps of "Examples / Gem" in upstream CI, in order.
source "$(dirname "$0")/nodraft/common.sh"
export MSYS_NO_PATHCONV=1
# The workflow turns this off, upstream CI has the default of Git on the runner.
result "core.autocrlf of Git on the runner" "$(git config --system core.autocrlf || echo unset)"
git config core.autocrlf true
git rm -rq --cached .
git reset -q --hard
parent=(ruby-463 ruby-output-base-test ruby-output-base-fix ruby-windows-logs-test ruby-windows-logs-fix)
start() { use "$@"; cd examples/gem; echo "$ruby" >.ruby-version; }
crs() { echo "$(tr -dc '\r' <"$1" | wc -c | tr -d ' ') of $(wc -l <"$1" | tr -d ' ') lines end with CR"; }
until_lock() {
  result "$ruby, Gemfile.lock in the checkout" "$(crs Gemfile.lock)"
  cp Gemfile.lock "$root/../lock-before"
  must_pass b build ...
  must_pass b run lib/gem:add-numbers 2
  must_pass b run lib/gem:print-version
  must_pass b run @ruby -- -e "puts RUBY_VERSION"
  must_pass b run @ruby//:bundle -- lock
  result "$ruby, Gemfile.lock after bundle lock" "$(crs Gemfile.lock)"
  echo "changed by bundle lock:"
  diff "$root/../lock-before" Gemfile.lock | cat -A || true
  must_pass b run @ruby//:gem -- info
}
copy() { result "$ruby, Gemfile.lock in the bundle repository" "$(crs D:/b/external/rules_ruby++ruby+bundle/Gemfile.lock)"; }
after_lock() {
  must_pass b run @bundle//bin:rake -- --version
  ! grep 'lockfile needs to be updated' "$log" || { echo "WRONG: the install failed"; exit 1; }
  copy
  must_pass b run @bundle//bin:rspec -- --help
  must_pass b run :gem-release -- --help
  must_pass b test --test_output=errors ...
  must_pass b coverage //spec:add //spec:plain
  grep -q "SF:.*lib/gem/add.rb" bazel-testlogs/spec/add/coverage.dat
}
