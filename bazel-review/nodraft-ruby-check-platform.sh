# Why does //spec:check_platform of #488 fail on TruffleRuby? This row shows the cause, it has no fix.
source "$(dirname "$0")/nodraft/common.sh"
use ruby-488
cd examples/gem
echo 4.0.7 >.ruby-version
must_pass b test --test_output=errors //spec:check_platform
echo truffleruby-40.0.0 >.ruby-version
status=0
b test --test_output=errors //spec:check_platform >"$log" 2>&1 || status=$?
cat "$log"
grep -qE 'out of [1-9][0-9]* tests?:' "$log" || { echo "WRONG: no tests ran"; exit 1; }
result "//spec:check_platform on TruffleRuby" "exit $status"

# The commands of the spec, by hand.
truffleruby=$(ls -d "$(b info output_base 2>/dev/null)"/external/rules_ruby*/dist/bin/truffleruby | head -n 1)
"$truffleruby" --version
check="$root/ruby/private/bundle_install/check_platform.rb"
try() { local code=0; echo "--- $*"; "$truffleruby" "$@" 2>&1 || code=$?; echo "RESULT exit $code: ${*##*/}"; }
bundle=$(mktemp -d)
echo "RbConfig::CONFIG['arch'] = 'universal-darwin22'" >"$bundle/universal.rb"
mkdir -p "$bundle/ruby/4.0.0/extensions/x86_64-linux/4.0.0/json-2.9.1" "$bundle/ruby/4.0.0/gems/nokogiri-1.18.0-x86_64-linux-gnu"
try -e 'p RbConfig::CONFIG["arch"], RbConfig.ruby'
try -r "$bundle/universal.rb" -e 'p RbConfig::CONFIG["arch"]'
try -e 'p Dir.glob("*/*/extensions/*/*/*", base: ARGV[0]), Dir.glob("*/*/gems/*", base: ARGV[0])' "$bundle"
try "$check" "$bundle" "$bundle/marker" x86_64-linux
try "$check" "$bundle" "$bundle/marker" other
for target in 'aarch64|arm64 darwin' 'x86_64|x64 darwin' 'x86_64|x64 linux'; do
  try -r "$bundle/universal.rb" "$check" "$bundle" "$bundle/marker" $target
done
[[ $status != 0 ]] || { echo "WRONG: the failure of CI did not happen"; exit 1; }
