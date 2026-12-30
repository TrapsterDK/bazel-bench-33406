source "$(dirname "${BASH_SOURCE[0]}")/pairs.sh"
fix=c8a88400bd1cb68b841d34ee12f7b409e3898f8e
fetch_fix "$fix"
build base
git checkout -q "$fix"
build fix
bazel shutdown
python3 "$P/../bazel-review/worker-sandbox.py" "$out/bazel-base" "$out/bazel-fix" "$out/measure"
