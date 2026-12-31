source "$(dirname "${BASH_SOURCE[0]}")/perf-windows.sh"
smoke perf-33892.py
git apply "$P/../bazel-review/worker-inputs-before.patch" "$P/../bazel-review/worker-inputs-fix.patch"
build_exe fix
git apply -R "$P/../bazel-review/worker-inputs-fix.patch"
build_exe base
measure perf-33892.py
