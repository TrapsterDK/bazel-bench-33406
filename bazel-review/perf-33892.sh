source "$(dirname "${BASH_SOURCE[0]}")/perf-windows.sh"
git apply "$P/../bazel-review/worker-inputs-before.patch" "$P/../bazel-review/worker-inputs-fix.patch"
build_exe fix
git apply -R "$P/../bazel-review/worker-inputs-fix.patch"
build_exe base
# Released versions cannot reuse sandboxed Java workers on Windows, so the smoke run needs these binaries.
bazel "${startup[@]}" shutdown
python "$P/../bazel-review/perf-33892.py" --smoke "$out/bazel-base.exe" "$out/bazel-fix.exe" "$out/smoke"
echo "smoke run done after $SECONDS s"
measure perf-33892.py
