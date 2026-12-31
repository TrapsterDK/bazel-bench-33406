# Many toolchains: hermetic-llvm's rules_cc tests build for many platforms and settings.
set -euo pipefail
export BENCH_SUBDIR=e2e/rules_cc
. "$(dirname "$0")/cc-analysis-bench-common.sh"
count_toolchains || true
python3 "$bench/cc-analysis-bench.py" "$work" 16 16000 //...
df -h "$work"
