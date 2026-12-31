source "$(dirname "${BASH_SOURCE[0]}")/shell-tests-rerun.sh"
rerun dynamic-await //src/test/shell/integration:execution_strategies_test
