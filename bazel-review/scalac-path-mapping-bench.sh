#!/usr/bin/env bash
# Measures builds of rules_scala with and without scalac-path-mapping.patch, in alternating pairs.
# Run from a rules_scala checkout. Every build starts from a cleaned output base and a new server;
# only the downloaded repositories stay. PAIRS and RUNNER_TEMP can be set for a short local run.
set -euo pipefail

bench="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pairs="${PAIRS:-12}"
work="${RUNNER_TEMP:-/tmp}/scalac-path-mapping"
file=scala/private/rule_impls.bzl
rm -rf "$work/cache" "$work/logs" "$work/sides"
mkdir -p "$work/logs" "$work/sides"
mapfile -t targets < "$bench/scalac-path-mapping-targets.txt"

git diff --quiet HEAD
cp "$file" "$work/sides/before"
git apply "$bench/scalac-path-mapping.patch"
cp "$file" "$work/sides/after"
if cmp -s "$work/sides/before" "$work/sides/after"; then echo "The patch does not change $file" >&2; exit 1; fi

bazel() { command bazel --nohome_rc --output_base="$work/output_base" "$@"; }

common=(--noannounce_rc --curses=no --color=no --noshow_progress --worker_verbose)
common+=(--remote_cache= "--disk_cache=$work/cache")
flag=(--experimental_output_paths=strip --worker_sandboxing --strategy=Javac=sandboxed)

busy() { awk '/^cpu /{print $2+$3+$4+$7+$8}' /proc/stat; }

# build LOG ARGS...: runs one build and writes its wall time in ms and CPU time in ticks.
build() {
  local log="$work/logs/$1" cpu start
  shift
  cpu="$(busy)"
  start="$(date +%s%N)"
  if ! bazel build "${common[@]}" "$@" "${targets[@]}" > "$log" 2>&1; then
    tail -n 60 "$log"
    echo "The build of $log failed" >&2
    exit 1
  fi
  echo "$((($(date +%s%N) - start) / 1000000)) $(($(busy) - cpu))" > "$log.time"
}

fresh() {
  cp "$work/sides/$1" "$file"
  rm -rf "$work/cache"
  bazel clean > /dev/null 2>&1
  bazel shutdown
}

# Loading, analysis and downloads are not part of the first build.
first() {
  local log="$1"
  shift
  if ! bazel build "${common[@]}" "$@" --nobuild "${targets[@]}" > "$work/logs/$log.analysis" 2>&1; then
    tail -n 60 "$work/logs/$log.analysis"
    exit 1
  fi
  build "$log" "$@"
}

flag_case() {
  fresh "$2"
  first "$1.$2.first" -c fastbuild "${flag[@]}"
  build "$1.$2.second" -c opt "${flag[@]}" "--execution_log_json_file=$work/exec.json"
  python3 -I "$bench/scalac-path-mapping-report.py" hits "$work/exec.json" > "$work/logs/$1.$2.second.hits"
  du -sm "$work/cache" | cut -f1 > "$work/logs/$1.$2.cache"
}

plain_case() {
  fresh "$2"
  first "$1.$2.plain" -c fastbuild
}

echo "$(command bazel --nohome_rc --output_base="$work/output_base" version --gnu_format 2> /dev/null), $(nproc) CPUs, $(git rev-parse HEAD), $pairs pairs"

# Not measured: downloads everything.
fresh before
first warm.flag -c fastbuild "${flag[@]}"
first warm.plain -c fastbuild

for ((i = 0; i < pairs; i++)); do
  if ((i % 2)); then order=(after before); else order=(before after); fi
  if ((i / 2 % 2)); then cases=(plain_case flag_case); else cases=(flag_case plain_case); fi
  for case in "${cases[@]}"; do
    for side in "${order[@]}"; do "$case" "$i" "$side"; done
  done
  python3 -I "$bench/scalac-path-mapping-report.py" pair "$work/logs" "$i"
done

bazel shutdown
python3 -I "$bench/scalac-path-mapping-report.py" report "$work/logs" "$pairs"
