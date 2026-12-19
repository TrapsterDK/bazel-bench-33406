#!/usr/bin/env bash
# unix.sh <root>: the tests, and a build for macOS that also runs there.
set -uo pipefail
failed=0
o=(--lockfile_mode=off --curses=no --show_progress_rate_limit=30)
for sdk in pkg tar; do
  cd "$1/$sdk"
  # rc and cc: with the repo contents cache too, which moves the repo.
  bazel --nohome_rc test "${o[@]}" --repo_contents_cache="$1/cc" --keep_going --test_output=all //tests/macos_sdk/...
  code=$?; echo "=== SDK from the $sdk: bazel test: exit code $code"; [ $code = 0 ] || failed=1
  bazel --nohome_rc build "${o[@]}" --repo_contents_cache="$1/cc" --platforms=@llvm//platforms:macos_aarch64 //proof:main
  code=$?; echo "=== SDK from the $sdk: build: exit code $code"; [ $code = 0 ] || failed=1
  file -L bazel-bin/proof/main || true
  if [ "$(uname)" = Darwin ]; then
    "$(bazel --nohome_rc cquery "${o[@]}" --repo_contents_cache="$1/cc" --platforms=@llvm//platforms:macos_aarch64 --output=files //proof:main 2>/dev/null)"
    echo "=== SDK from the $sdk: run: exit code $?"
  fi
  repo=$(bazel --nohome_rc info output_base 2>/dev/null)/external/+osx+macos_sdk
  ls -ld "$repo"
  echo "=== SDK from the $sdk: symlinks: $(find -L "$repo" -maxdepth 0 >/dev/null; find "$repo/" -type l | wc -l) disk: $(du -sh "$repo/" | cut -f1)"
  find "$repo/" -type l | head -5
  bazel --nohome_rc shutdown
done
exit $failed
