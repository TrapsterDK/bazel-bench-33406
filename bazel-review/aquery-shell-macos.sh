set -eu
netstat -rn -f inet6 | grep '^default' || true
perl -pi -e 's/if is_darwin && has_ipv6_default_route; then/if false; then/' src/test/shell/testenv.sh
git diff --stat --exit-code && { echo "testenv.sh did not change"; exit 1; }
bazel test --noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --test_output=errors \
  --local_test_jobs=2 --test_timeout=72,360,1080,4320 //src/test/shell/integration:aquery_test
