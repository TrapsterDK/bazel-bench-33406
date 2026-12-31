#!/usr/bin/env bash
# Runs //test/path_mapping/... of rules_scala with scalac-path-mapping.patch, then a small build
# with a mapped Scalac. USE_BAZEL_VERSION selects another Bazel than the .bazelversion file.
set -euo pipefail

bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="${RUNNER_TEMP:-/tmp}"
startup=(--nohome_rc)
python=python3
if [ "${RUNNER_OS:-}" = Windows ]; then
  bench="$(cygpath -m "$bench")"
  work="$(cygpath -m "$work")"
  startup+=(--output_user_root=C:/b)
  python=python
fi

git diff --quiet HEAD
git apply "$bench/scalac-path-mapping.patch"

if [ "${USE_BAZEL_VERSION:-}" = last_green ]; then
  USE_BAZEL_VERSION="$(curl -fsS https://storage.googleapis.com/bazel-builds/last_green_commit/github.com/bazelbuild/bazel.git/publish-bazel-binaries)"
  test -n "$USE_BAZEL_VERSION"
fi
if [ -n "${USE_BAZEL_VERSION:-}" ]; then
  export USE_BAZEL_VERSION
  # The nested Bazel of the tests reads this file too, and has to find the same version.
  printf '%s\n' 'common --lockfile_mode=update' 'test --test_env=PATH --test_env=USE_BAZEL_VERSION' >> .bazelrc
fi
# Bazelisk prints its own version on another line.
version="$(bazel "${startup[@]}" version --gnu_format | tr -d '\r' | sed -n 's/^bazel /bazel /p')"
test -n "$version"
echo "$version, ${RUNNER_OS:-local}, $(git rev-parse HEAD)"

tests=(
  //test/path_mapping:deploy_jar_test
  //test/path_mapping:scalac_generated_source_test
  //test/path_mapping:scalac_jvm_flag_test
  //test/path_mapping:scalac_option_test
  //test/path_mapping:scalac_semanticdb_test
  //test/path_mapping:scalac_test
  //test/path_mapping:worker_key_2.13.18_test
  //test/path_mapping:worker_key_3.3.9_test
)
common=(--noannounce_rc --curses=no --color=no --noshow_progress)
result=0
bazel "${startup[@]}" test "${common[@]}" --keep_going --nocache_test_results --test_output=errors \
  --local_resources=nested_bazel=1 "--build_event_json_file=$work/path-mapping-tests.json" \
  //test/path_mapping/... || result=1
"$python" -I "$bench/scalac-path-mapping-ran.py" "$work/path-mapping-tests.json" "${tests[@]}" || result=1

flags=(--experimental_output_paths=strip)
case "$version" in
  # These versions do not sandbox a mapped action by themselves. Windows has no sandbox for
  # actions without a worker, so only Scalac is mapped here.
  "bazel 7."*) flags+=(--worker_sandboxing '--modify_execution_info=^(?!Scalac$).*=-supports-path-mapping') ;;
esac
echo "Build flags: ${flags[*]}"
bazel "${startup[@]}" build "${common[@]}" --worker_verbose "${flags[@]}" \
  "--execution_log_json_file=$work/path-mapping-exec.json" \
  //test:HelloLib //test/path_mapping:binary //test/path_mapping:library_2.13.18 \
  //test/path_mapping:library_3.3.9 //test/proto:test_strip_import_prefix || result=1
"$python" -I "$bench/scalac-path-mapping-mapped.py" "$work/path-mapping-exec.json" || result=1

# SemanticDB files are named after their source, so this fails if a generated source is mapped.
bazel "${startup[@]}" build "${common[@]}" "${flags[@]}" \
  --extra_toolchains=//test/semanticdb:semanticdb_nobundle_toolchain \
  //test/path_mapping:generated_source || result=1

bazel "${startup[@]}" shutdown
exit "$result"
