source "$(dirname "${BASH_SOURCE[0]}")/pairs.sh"
fix=6ecea9bf800919009194a845398035ca0c9dfca6
count=$P/../bazel-review/idle-scan-count.patch
fetch_fix "$fix"
build base
git apply "$count"
build base-count
git apply -R "$count"
git checkout -q "$fix"
build fix
git apply "$count"
build fix-count
bazel shutdown
python3 "$P/../bazel-review/idle-scan.py" "$out"/bazel-{base,fix,base-count,fix-count} "$out/measure"
