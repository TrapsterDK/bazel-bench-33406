#!/usr/bin/env bash
# Review round of the path mapping change of rules_scala: its tests fail when a part is taken
# out, pass with the change, and builds with mapped paths behave as the texts say.
set -euo pipefail

bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
name="$bench/scalac-path-mapping-review2"
work="${RUNNER_TEMP:-/tmp}"
common=(--noannounce_rc --curses=no --color=no --noshow_progress)
p=//test/path_mapping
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
worker_builds() { # <log>: compiles with two Scala versions in one server
  bazel --nohome_rc shutdown
  bazel --nohome_rc clean
  : > "$1"
  for version in 2.13.18 3.3.9; do
    bazel --nohome_rc build "${common[@]}" --worker_verbose --experimental_output_paths=strip \
      --worker_sandboxing --strategy=Javac=sandboxed --worker_max_instances=Scalac=1 \
      "$p:library_$version" >> "$1" 2>&1 || { tail -40 "$1"; return 1; }
  done
}
changed='Scalac .*can no longer be used, because its files have changed'

git diff --quiet HEAD
echo "base $(git rev-parse HEAD), $(uname -s), $(bazel --nohome_rc version --gnu_format | grep '^bazel ')"
git apply "$name.patch"
git add -A
code=0
[ "$(git write-tree)" = "$(cat "$name.tree")" ] || code=1
result "tree is that of the reviewed commit" "$code"

echo "== Without the environment variable, the mapped options and the short label"
sed -i -e '/RULES_SCALA_SCALA_VERSION/d' -e 's/opt.replace(output_root, jar.root.path)/opt/' scala/private/rule_impls.bzl
sed -i 's/jar_path = jar.short_path,/jar_path = path,/' scala/private/common.bzl
git diff --stat
[ "$(git diff --numstat | awk '{n += $1 + $2} END {print n}')" = 5 ]
run_tests "$work/mutated.json" $p/... || true
code=0
python3 -I "$name.py" "$work/mutated.json" $p:scalac_test=PASSED $p:deploy_jar_test=PASSED \
  $p:build_test=FAILED $p:scalac_semanticdb_test=FAILED $p:scalac_strict_deps_test=FAILED \
  $p:worker_key_2.13.18_test=FAILED $p:worker_key_3.3.9_test=FAILED || code=1
result "tests catch the missing parts" "$code"
code=0
worker_builds "$work/workers-mutated.log" || code=1
echo "without the variable, workers stopped: $(grep -c "$changed" "$work/workers-mutated.log" || true)"
grep -q "$changed" "$work/workers-mutated.log" || code=1
result "without the variable a worker is stopped" "$code"

echo "== With the change"
git checkout -q -- scala
code=0
worker_builds "$work/workers.log" || code=1
echo "with the variable, workers created: $(grep -c 'Created new.*Scalac' "$work/workers.log" || true), stopped: $(grep -c "$changed" "$work/workers.log" || true)"
if grep -q "$changed" "$work/workers.log"; then code=1; fi
result "with the variable no worker is stopped" "$code"

tests=() wanted=()
while read -r label; do tests+=("$label"); wanted+=("$label=PASSED"); done < "$name.txt"
code=0
run_tests "$work/change.json" "${tests[@]}" $p/... //test/semanticdb/... //test/missing_direct_deps/... \
  //test/scalac_exec_group/... || code=1
python3 -I "$name.py" "$work/change.json" "${wanted[@]}" || code=1
result "${#tests[@]} named tests and four packages" "$code"

# The full run above stored a pass of build_test. Taking the mapped options out has to run it again.
cached() { # <events file>
  rm -f "$1"
  bazel --nohome_rc test "${common[@]}" --test_output=errors --local_resources=nested_bazel=2 \
    "--build_event_json_file=$1" $p:build_test
}
code=0
cached "$work/cached.json" > "$work/cached.log" 2>&1 || code=1
grep 'build_test .*PASSED' "$work/cached.log" || true
grep -q '(cached) PASSED' "$work/cached.log" || code=1
sed -i 's/opt.replace(output_root, jar.root.path)/opt/' scala/private/rule_impls.bzl
if git diff --quiet; then code=1; fi
cached "$work/again.json" > "$work/again.log" 2>&1 || true
grep 'build_test .*\(PASSED\|FAILED\)' "$work/again.log" || true
python3 -I "$name.py" "$work/again.json" $p:build_test=FAILED || code=1
git checkout -q -- scala
result "a change of the mapped options reuses no old pass" "$code"

strip=(--experimental_output_paths=strip --worker_sandboxing)
code=0
bazel --nohome_rc clean
bazel --nohome_rc build "${common[@]}" "${strip[@]}" --strategy=Javac=sandboxed \
  "--execution_log_json_file=$work/exec.json" \
  //test:HelloLib $p:binary $p:library_2.13.18 $p:library_3.3.9 //test/proto:test_strip_import_prefix || code=1
python3 -I "$bench/scalac-path-mapping-mapped.py" "$work/exec.json" || code=1
result "build with mapped Scalac actions in workers" "$code"

code=0
bazel --nohome_rc aquery "${common[@]}" "${strip[@]}" "mnemonic(\"Scalac\", $p:binary)" > "$work/on.txt" || code=1
bazel --nohome_rc aquery "${common[@]}" "${strip[@]}" --modify_execution_info=Scalac=-supports-path-mapping \
  "mnemonic(\"Scalac\", $p:binary)" > "$work/off.txt" || code=1
grep -q 'bazel-out/cfg/' "$work/on.txt" || code=1
grep -q '^  Command Line:' "$work/off.txt" || code=1
if grep -q 'bazel-out/cfg/' "$work/off.txt"; then code=1; fi
result "the README flag turns mapping off" "$code"

echo "== Which flags does this Bazel need? Information for the replies, no result"
probe() { # <name> <flags...>
  what="$1"; shift
  bazel --nohome_rc shutdown; bazel --nohome_rc clean
  if bazel --nohome_rc build "${common[@]}" --experimental_output_paths=strip "$@" $p:binary > "$work/probe.log" 2>&1; then
    echo "PROBE $what: builds"
  else
    echo "PROBE $what: fails"; grep -E "ERROR|No such file|not found|cannot|Cannot" "$work/probe.log" | cut -c1-400 | head -8
  fi
}
probe "--worker_sandboxing only" --worker_sandboxing
probe "Javac sandboxed only" --strategy=Javac=sandboxed
probe "both" --worker_sandboxing --strategy=Javac=sandboxed

echo "== Later versions without a worker or strategy flag"
bazel --nohome_rc clean
bazel --nohome_rc shutdown
for version in 8.9.0 9.4.0; do
  export USE_BAZEL_VERSION="$version"
  code=0
  [ "$(bazel --nohome_rc version --gnu_format | tail -1)" = "bazel $version" ] || code=1
  rm -f "$work/later.json"
  bazel --nohome_rc build "${common[@]}" --lockfile_mode=off --experimental_output_paths=strip \
    "--execution_log_json_file=$work/later.json" $p:binary > "$work/later.log" 2>&1 || code=1
  if [ "$code" = 0 ]; then
    python3 -I "$bench/scalac-path-mapping-mapped.py" "$work/later.json" || code=1
  else
    grep ERROR "$work/later.log" | cut -c1-400 | head -8 || true
  fi
  result "Bazel $version builds with only the strip flag" "$code"
  bazel --nohome_rc clean
  bazel --nohome_rc shutdown
done
unset USE_BAZEL_VERSION

[ "$failed" = 0 ] && echo "RESULT ALL: PASS" || echo "RESULT ALL: FAIL"
exit "$failed"
