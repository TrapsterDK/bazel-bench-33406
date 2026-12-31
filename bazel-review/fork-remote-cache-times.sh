# Times each method of remote_repo_contents_cache_test in a shard of its own, with the normal limit of 900 s:
# with the fork's patches, on the release candidate they are based on, and with the patches again.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
target=//src/test/py/bazel:remote_repo_contents_cache_test
source_file=src/test/py/bazel/bzlmod/remote_repo_contents_cache_test.py
base=220b36d59e63de2472a7eb56fc42f5385eac6642 # 10.0.0rc5
patched_dir=$PWD
base_dir=../base # relative, since git gets no converted paths on Windows
log=$(dirname "$PWD")/times.log
git fetch -q --depth=1 origin "$base" && git worktree add -q --detach "$base_dir" "$base" || exit 1

run() {
  local label=$1 count
  cd "$2" || exit 1
  count=$(grep -c '^  def test' "$source_file")
  echo "RUN $label $(git rev-parse HEAD) methods=$count"
  timed "$label" "$target" --test_sharding_strategy=forced="$count" --test_output=all --test_timeout=900 | tee -a "$log"
  # The next run has a server of its own, and the two would share the memory.
  bazel ${startup[@]+"${startup[@]}"} shutdown
  df -h . "$shared"
}
compare() {
  tr -d '\r' < "$log" | awk '
    $1 == "METHOD" { time[$2, $3] = $4; names[$3]; total[$2] += $4; if ($4 > max[$2]) max[$2] = $4; n[$2]++ }
    END {
      for (name in names) {
        b = ("base", name) in time ? time["base", name] : "-"
        p = ("patched-1", name) in time ? time["patched-1", name] : "-"
        q = ("patched-2", name) in time ? time["patched-2", name] : "-"
        print "COMPARE", name, "base=" b, "patched-1=" p, "patched-2=" q
        if (b != "-" && p != "-") { both1++; base1 += b; patched1 += p }
        if (b != "-" && q != "-") { both2++; base2 += b; patched2 += q }
      }
      for (label in n) print "TOTAL", label, "methods=" n[label], "sum=" total[label], "max=" max[label]
      if (both1) print "TOTAL in both, methods=" both1, "base=" base1, "patched-1=" patched1
      if (both2) print "TOTAL in both, methods=" both2, "base=" base2, "patched-2=" patched2
    }' | sort
}
run patched-1 "$patched_dir"
run base "$patched_dir/$base_dir"
compare
run patched-2 "$patched_dir"
compare
! grep -E '^RESULT .* exit=[1-9]' "$log"
