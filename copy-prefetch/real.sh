# Builds Bazel with the given patches and lets it create symlinks to files that are being prefetched,
# without native symlinks. Fails if any round fails.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../copy-prefetch
label=$1
shift
for p in "$@"; do
  git apply "$D/$p.patch" || exit 1
done
bz build //src:bazel || exit 1
cp -L bazel-bin/src/bazel.exe /c/race-bazel.exe || exit 1
bz shutdown
cp -r "$D/race" /c/race && cd /c/race || exit 1
race() {
  local cmd=$1
  shift
  /c/race-bazel.exe --nohome_rc --nosystem_rc --output_user_root=C:/r "$cmd" --color=no --curses=no "$@"
}
build() {
  race build --disk_cache=C:/race-disk --remote_download_outputs=minimal --jobs=16 \
    --show_progress_rate_limit=60 --verbose_failures --output_groups="$1" :race
}
race version
build files || exit 1
failed=0
shared=0
rounds=10
for round in $(seq $rounds); do
  race clean || exit 1
  # Downloads the files, so that the links are created as copies right away.
  build fetched || exit 1
  build links > links.log 2>&1
  code=$?
  cat links.log
  [ $code = 0 ] || failed=$((failed + 1))
  grep -q "another process" links.log && shared=$((shared + 1))
  echo "ROUND $label $round exit=$code"
  df -h /c | tail -1
done
race shutdown
echo "RESULT $label failed=$failed of $rounds, errors naming another process in $shared"
[ $failed = 0 ]
