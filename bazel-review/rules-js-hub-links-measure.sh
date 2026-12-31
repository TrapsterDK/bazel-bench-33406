# Loading time and heap of the npm hub: the stacked PR (base) and the change on top of it.
set -eu
patches=$PWD/../bench/bazel-review
log=$PWD/../round.log
trap '[ $? = 0 ] || tail -n 50 "$log"' EXIT
git worktree add --detach ../changed HEAD
(cd ../changed && git apply "$patches/rules-js-hub-links-test.patch" "$patches/rules-js-hub-links-fix.patch")
flags="--noannounce_rc --color=no --curses=no --lockfile_mode=off"

heap() { bazel info $flags used-heap-size-after-gc 2> /dev/null; }

for version in 9.4.0 7.7.1; do
  export USE_BAZEL_VERSION=$version
  for tree in "$PWD" "$PWD/../changed"; do
    (cd "$tree" && bazel query $flags //:all > /dev/null)
  done
  for round in 1 2 3 4 5; do
    for name in base changed; do
      tree=$PWD
      [ $name = base ] || tree=$PWD/../changed
      (
        cd "$tree"
        bazel shutdown
        # Evaluates the module extension and loads what doesn't depend on defs.bzl.
        bazel query $flags @npm//:BUILD.bazel > /dev/null
        before=$(heap)
        start=$(date +%s%N)
        bazel query $flags //:all > targets.txt
        end=$(date +%s%N)
        after=$(heap)
        echo "RESULT $version $name $round ms=$(((end - start) / 1000000)) before=$before after=$after targets=$(wc -l < targets.txt)"
        rm targets.txt
      ) > "$log" 2>&1
      grep '^RESULT' "$log"
    done
  done
  (cd ../changed && bazel shutdown)
  bazel shutdown
done
