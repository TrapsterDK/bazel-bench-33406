#!/usr/bin/env bash
# Builds the same rules_scala targets with sandboxed Scalac workers, on the base and with
# scalac-path-mapping.patch. Prints one RESULT line per case and runs all cases.
set -euo pipefail

bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="${RUNNER_TEMP:-/tmp}"
root="$work/cases"
python=python3
if [ "${RUNNER_OS:-}" = Windows ]; then
  bench="$(cygpath -m "$bench")"
  work="$(cygpath -m "$work")"
  root=C:/b
  python=python
fi

git diff --quiet HEAD
# These libraries give the base the Scala versions that only the patch has targets for.
mkdir sandbox_case
printf 'object Main\n' > sandbox_case/Main.scala
cat > sandbox_case/BUILD <<'BUILD'
load("//scala:scala.bzl", "scala_library")

[
    scala_library(
        name = "library_" + version,
        srcs = ["Main.scala"],
        scala_version = version,
    )
    for version in ["2.13.18", "3.3.9"]
]
BUILD

startup=(--nohome_rc "--output_user_root=$root")
# Bazelisk prints its own version on another line.
version="$(bazel "${startup[@]}" version --gnu_format | tr -d '\r' | sed -n 's/^bazel /bazel /p')"
test -n "$version"
echo "$version, ${RUNNER_OS:-local}, $(git rev-parse HEAD)"
bazel "${startup[@]}" shutdown

last=0
number=0
# run_case NAME SYMLINKS [BUILD FLAG...]
run_case() {
  local name="$1" symlinks="$2" id log exec_log code=0 denied path scalac
  shift 2
  number=$((number + 1))
  # Short, because Windows limits the length of paths.
  id="c$number"
  log="$work/$id.log"
  exec_log="$work/$id.json"
  # An own output base, so that no worker and no result of another case is used.
  local options=("${startup[@]}" "--output_base=$root/$id" "$symlinks")
  echo "=== $name: $symlinks $*"
  bazel "${options[@]}" build --noannounce_rc --curses=no --color=no --noshow_progress \
    --keep_going --worker_verbose "--execution_log_json_file=$exec_log" "$@" \
    //test:HelloLib //test/path_mapping:binary //test/proto:test_strip_import_prefix \
    //sandbox_case:library_2.13.18 //sandbox_case:library_3.3.9 > "$log" 2>&1 || code=$?
  tr -d '\r' < "$log" | grep -v 'warning: \[path\]' || true
  bazel "${options[@]}" shutdown || true
  denied="$(grep -c '^java.io.IOException: .*bazel-workers.*(Permission denied)' "$log" || true)"
  path="$(tr -d '\r' < "$log" | sed -n 's/^java.io.IOException: .*bazel-workers\/\(.*\) (Permission denied)$/\1/p' | head -n 1)"
  scalac="$("$python" -I "$bench/scalac-path-mapping-mapped.py" "$exec_log" 2>&1 | tr -d '\r' | tail -n 1 || true)"
  results+=("RESULT $name: exit $code, $denied sandbox files could not be deleted${path:+ (first: $path)}; $scalac; $version")
  last="$code"
}

results=()
sandbox=(--worker_sandboxing)
# Windows has no sandbox for actions without a worker, so only Scalac is mapped.
strip=(--experimental_output_paths=strip --worker_sandboxing
  '--modify_execution_info=^(?!Scalac$).*=-supports-path-mapping')

run_case "base, worker sandboxing" --nowindows_enable_symlinks "${sandbox[@]}"
run_case "base, strip" --nowindows_enable_symlinks "${strip[@]}"
git apply "$bench/scalac-path-mapping.patch"
run_case "patch, strip" --nowindows_enable_symlinks "${strip[@]}"
run_case "patch, strip, symlinks" --windows_enable_symlinks "${strip[@]}"
run_case "patch, no flag" --nowindows_enable_symlinks
default="$last"

printf '%s\n' "${results[@]}"
# Only the default has to pass; the other cases are measurements.
exit "$default"
