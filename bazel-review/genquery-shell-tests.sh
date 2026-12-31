source "$(dirname "${BASH_SOURCE[0]}")/shell-tests-rerun.sh"
rerun genquery-scope //src/test/shell/integration:bazel_query_test //src/test/py/bazel:remote_repo_contents_cache_rewinding_test
