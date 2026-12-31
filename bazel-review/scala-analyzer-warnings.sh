source "$(dirname "$0")/small-fixes/common.sh"

analyzer=//third_party/dependency_analyzer/src/main:dependency_analyzer

use scala-analyzer
for version in 2.12.21 2.13.18; do
  must_pass b test --test_output=errors --repo_env=SCALA_VERSION=$version //third_party/...
done
must_pass b test --test_output=errors --repo_env=SCALA_VERSION=3.3.9 "$analyzer" //third_party/dependency_analyzer/src/test:test_optionsparser

echo "=== for information: the script that CONTRIBUTING.md names"
echo 'common --noannounce_rc' >>.bazelrc
code=0
RULES_SCALA_TEST_VERBOSE=1 ./dangerous_test_thirdparty_version.sh >"$log" 2>&1 || code=$?
tail -n 80 "$log"
echo "exit code $code"

no_warnings() {
  b build --repo_env=SCALA_VERSION=2.13.18 "$analyzer" >"$out" 2>&1 || { cat "$out"; return 1; }
  if grep -E '[0-9]+ warnings? *$|deprecation' "$out"; then echo "scalac warned"; return 1; fi
}
use
b clean
must_fail 'scalac warned' no_warnings
use scala-analyzer
b clean
must_pass no_warnings
