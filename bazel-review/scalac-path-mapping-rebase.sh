#!/usr/bin/env bash
# The rebased path mapping change of rules_scala: its tests fail on the base where they should,
# its tests and those of test/semanticdb pass with it, and a build with mapped paths works.
# Must run in bash 3.2 (macOS).
set -euo pipefail

bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
name="$bench/scalac-path-mapping-rebase"
work="${RUNNER_TEMP:-/tmp}"
common=(--noannounce_rc --curses=no --color=no --noshow_progress)
failed=0
result() { # <name> <exit code>
  if [ "$2" = 0 ]; then echo "RESULT $1: PASS"; else echo "RESULT $1: FAIL"; failed=1; fi
}
run_tests() { # <events file> <labels...>
  events="$1"; shift
  rm -f "$events"
  bazel --nohome_rc test "${common[@]}" --keep_going --nocache_test_results --test_output=errors \
    --local_resources=nested_bazel=2 "--build_event_json_file=$events" "$@"
}

git diff --quiet HEAD
echo "base $(git rev-parse HEAD), $(uname -s), $(bazel --nohome_rc version --gnu_format | grep '^bazel ')"

p=//test/path_mapping
echo "== Tests of the change, on the base without the change to scala/"
git apply --include='test/*' "$name.patch"
git diff --quiet HEAD -- scala
run_tests "$work/base.json" $p/... || true
code=0
python3 -I "$name.py" "$work/base.json" \
  $p:deploy_jar_test=PASSED $p:scalac_test=FAILED $p:scalac_semanticdb_test=FAILED \
  $p:worker_key_2.13.18_test=FAILED $p:worker_key_3.3.9_test=FAILED || code=1
result "base shows the fault" "$code"

echo "== With the change"
git apply --include='scala/*' "$name.patch"
git add -A
code=0
[ "$(git write-tree)" = "$(cat "$name.tree")" ] || code=1
result "tree is that of the rebased commit" "$code"

tests=() wanted=()
while read -r label; do
  # The other tests are the ones that compile through the changed action; Linux runs them all.
  case "$(uname -s) $label" in
    Linux*|*" $p:"*|*" //test/semanticdb:"*) tests+=("$label"); wanted+=("$label=PASSED") ;;
  esac
done < "$name.txt"
code=0
# The patterns add tests that the list does not name.
run_tests "$work/change.json" "${tests[@]}" $p/... //test/semanticdb/... || code=1
python3 -I "$name.py" "$work/change.json" "${wanted[@]}" || code=1
result "${#tests[@]} named tests, and all of test/path_mapping and test/semanticdb" "$code"

# Bazel 7 does not sandbox a worker with mapped paths by itself; only Scalac is mapped here.
flags=(--experimental_output_paths=strip --worker_sandboxing
  '--modify_execution_info=^(?!Scalac$).*=-supports-path-mapping')
code=0
bazel --nohome_rc build "${common[@]}" "${flags[@]}" "--execution_log_json_file=$work/exec.json" \
  //test:HelloLib $p:binary $p:library_2.13.18 $p:library_3.3.9 //test/proto:test_strip_import_prefix || code=1
python3 -I "$bench/scalac-path-mapping-mapped.py" "$work/exec.json" || code=1
result "build with mapped Scalac actions in workers" "$code"

code=0
bazel --nohome_rc build "${common[@]}" "${flags[@]}" \
  --extra_toolchains=//test/semanticdb:semanticdb_nobundle_toolchain $p:generated_source || code=1
result "SemanticDB of a generated source" "$code"

bazel --nohome_rc shutdown
[ "$failed" = 0 ] && echo "RESULT ALL: PASS" || echo "RESULT ALL: FAIL"
exit "$failed"
