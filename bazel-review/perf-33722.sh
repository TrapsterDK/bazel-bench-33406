source "$(dirname "${BASH_SOURCE[0]}")/perf-windows.sh"
smoke perf-33722.py
build_exe base
git apply "$P/../bazel-review/worker-windows.patch"
build_exe fix
measure perf-33722.py
