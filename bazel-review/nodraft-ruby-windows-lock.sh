# After "bundle lock", the install of JRuby on Windows fails because Gemfile.lock has CRLF line endings.
source "$(dirname "$0")/nodraft/ruby-ci.sh"
ruby=jruby-10.1.2.0
start "${parent[@]}"
until_lock
cat >read.rb <<'R'
puts "text mode read of Gemfile.lock has CR: #{File.open(ARGV[0], 'r:UTF-8', &:read).include?("\r")}"
R
must_pass b run @ruby -- "$(cygpath -m "$PWD/read.rb")" "$(cygpath -m "$PWD/Gemfile.lock")"
result "$ruby" "$(grep 'has CR' "$log" | tr -d '\r')"
rm read.rb
must_fail 'lockfile needs to be updated' b run @bundle//bin:rake -- --version
copy
sed -i 's/\r$//' Gemfile.lock
result "the same Gemfile.lock without CR" "$(crs Gemfile.lock)"
must_pass b run @bundle//bin:rake -- --version
for ruby in jruby-10.1.2.0 4.0.7; do
  start "${parent[@]}" ruby-lock-lf
  until_lock
  after_lock
  result "$ruby with the change" "all CI steps pass"
done
