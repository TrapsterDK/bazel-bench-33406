# The alternative: no exit after a failed install on Windows.
source "$(dirname "$0")/nodraft/ruby-ci.sh"
ruby=jruby-10.1.2.0
start "${parent[@]}" ruby-no-exit
until_lock
must_pass b run @bundle//bin:rake -- --version
must_pass b run @bundle//bin:rspec -- --help
must_pass b run :gem-release -- --help
must_pass b test --test_output=errors ...
result "$ruby without the exit line" "all CI steps pass"
