#!/usr/bin/env bash
# Runs tests of rules_scala with scalac-path-mapping.patch, and fails if a named test did not run.
set -euo pipefail

bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
events="${RUNNER_TEMP:-/tmp}/scalac-path-mapping-tests.json"
mapfile -t tests < "$bench/scalac-path-mapping-tests.txt"

git diff --quiet HEAD
git apply "$bench/scalac-path-mapping.patch"

status=0
bazel --nohome_rc test --noannounce_rc --curses=no --color=no --noshow_progress --keep_going \
  --nocache_test_results --test_output=errors --local_resources=nested_bazel=2 \
  "--build_event_json_file=$events" "${tests[@]}" || status=$?

python3 -I "$bench/scalac-path-mapping-ran.py" "$events" "${tests[@]}"
exit "$status"
