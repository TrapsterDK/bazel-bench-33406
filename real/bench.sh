#!/usr/bin/env bash
# Path mapped Java build through the hardlink-sandbox strategy of bazelbuild/bazel#33406, with hard
# links (the PR) or with the copy fallback forced for every file (-Dbench.hardlink_sandbox.force_copy,
# see force-copy.patch). Same binary, same disk, same workspace; only the JVM property differs.
#
# Usage: bench.sh <bazel.exe> <workspace> <results dir> <rounds> <scratch root>
set -euo pipefail

# Bazel and the Windows Python want Windows paths, not MSYS ones.
BAZEL=$(cygpath -m "$1")
WS=$(cygpath -m "$2")
RES=$(cygpath -m "$3")
ROUNDS=$4
ROOT=$(cygpath -m "$5")
HERE=$(cygpath -m "$(cd "$(dirname "$0")" && pwd)")
mkdir -p "$RES"

flags=(
  --color=no --curses=no --show_progress_rate_limit=30
  --experimental_output_paths=strip
  # Every path mapped spawn goes through hardlink-sandbox (no persistent workers); the rest local.
  --spawn_strategy=hardlink-sandbox,local
  --repository_cache="$ROOT/repo"
  --disk_cache=
  --noslim_profile
  --noexecution_log_sort
  # No convenience symlinks: the two arms share one workspace, and a bazel-ws junction left by one
  # arm would make //... of the other walk into a foreign execroot.
  --symlink_prefix=/
)

bz() {
  local arm=$1
  shift
  local startup=(--nohome_rc --nosystem_rc "--output_user_root=$ROOT/our-$arm")
  if [[ $arm == copy ]]; then
    startup+=(--host_jvm_args=-Dbench.hardlink_sandbox.force_copy=true)
  fi
  (cd "$WS" && "$BAZEL" "${startup[@]}" "$@")
}

now() { python -c 'import time; print(time.time())'; }

for arm in link copy; do
  echo "::group::warm-up $arm"
  bz "$arm" build "${flags[@]}" //... 2>&1 | tail -n 5
  bz "$arm" info output_base execution_root > "$RES/info-$arm.txt"
  # Which runner ran each spawn.
  bz "$arm" clean
  bz "$arm" build "${flags[@]}" --execution_log_json_file="$RES/execlog-$arm.json" //... 2>&1 | tail -n 3
  python "$HERE/spawns.py" "$RES/execlog-$arm.json" "$arm" warmup | cut -f3,4 | sort | uniq -c
  gzip -f "$RES/execlog-$arm.json"
  # Whether the staged inputs are hard links: keep one small sandbox and count the link counts.
  bz "$arm" clean
  bz "$arm" build "${flags[@]}" --sandbox_debug //l0/lib0 2>&1 | tail -n 3
  python "$HERE/inspect_sandbox.py" "$(sed -n 's/^output_base: //p' "$RES/info-$arm.txt")" > "$RES/sandbox-$arm.txt"
  cat "$RES/sandbox-$arm.txt"
  echo "::endgroup::"
done

# Actions that a build checked against the action cache ("N action cache hit" in its summary).
cache_hits() { sed -n 's/.* \([0-9][0-9]*\) action cache hit.*/\1/p' "$1" | tail -n 1 | grep . || echo 0; }

echo -e "round\tarm\tposition\tbuild_s\tnoop_s\tro_jars\trw_jars\tnoop_hits\tnoop2_s\tnoop2_hits" > "$RES/builds.tsv"
echo -e "arm\tround\tmnemonic\trunner\tinputs\tinput_mb\tsetup_ms\texec_ms\ttotal_ms" > "$RES/spawns.tsv"
for ((r = 0; r < ROUNDS; r++)); do
  if ((r % 2 == 0)); then order=(link copy); else order=(copy link); fi
  for pos in 0 1; do
    arm=${order[$pos]}
    # A fresh server and an empty output base every round (the repository cache is kept). Shut
    # down first: the previous server may still be emptying sandbox trash in the background, and
    # an expunge that races with it fails with "No such file or directory".
    bz "$arm" shutdown
    bz "$arm" clean --expunge
    t0=$(now)
    bz "$arm" build "${flags[@]}" --profile="$RES/prof-$arm-$r.json.gz" \
      --execution_log_json_file="$RES/exec-$arm-$r.json" //... > "$RES/build-$arm-$r.log" 2>&1
    t1=$(now)
    # A no-op build right after, to see whether the links touched anything Bazel checks.
    bz "$arm" build "${flags[@]}" --profile="$RES/prof-noop-$arm-$r.json.gz" \
      --execution_log_json_file="$RES/exec-noop-$arm-$r.json" //... > "$RES/noop-$arm-$r.log" 2>&1
    t2=$(now)
    ro=$(python "$HERE/readonly_jars.py" "$(sed -n 's/^execution_root: //p' "$RES/info-$arm.txt")")
    # A second no-op build: whether the re-check of the first one is paid once or every time.
    t3=$(now)
    bz "$arm" build "${flags[@]}" > "$RES/noop2-$arm-$r.log" 2>&1
    t4=$(now)
    python -c "import sys; a=sys.argv; print('\t'.join([a[1], a[2], a[3], '%.3f' % (float(a[5]) - float(a[4])), '%.3f' % (float(a[6]) - float(a[5])), a[9], a[10], '%.3f' % (float(a[8]) - float(a[7])), a[11]]))" \
      "$r" "$arm" "$pos" "$t0" "$t1" "$t2" "$t3" "$t4" "$ro" "$(cache_hits "$RES/noop-$arm-$r.log")" \
      "$(cache_hits "$RES/noop2-$arm-$r.log")" | tee -a "$RES/builds.tsv"
    tail -n 2 "$RES/build-$arm-$r.log"
    python "$HERE/spawns.py" "$RES/exec-$arm-$r.json" "$arm" "$r" >> "$RES/spawns.tsv"
    gzip -f "$RES/exec-$arm-$r.json" "$RES/exec-noop-$arm-$r.json"
  done
done

for arm in link copy; do bz "$arm" shutdown; done
