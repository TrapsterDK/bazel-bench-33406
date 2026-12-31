# Builds Bazel without and with the genquery scope change, and compares heap and time. Usage: genquery-scope-bench.sh synthetic|real
start=$(date +%s)
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
set -euo pipefail
review=$P/../bazel-review
python3 -I "$review/genquery-scope-selftest.py"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK ANDROID_NDK_HOME ANDROID_NDK_ROOT ANDROID_NDK_LATEST_HOME
df -h "$HOME"
free -m
work=$HOME/genquery-scope
mkdir -p "$work/bins"
bz build -c opt //src:bazel-dev
install -m 755 bazel-bin/src/bazel-dev "$work/bins/before"
git apply --include='src/main/*' "$review/genquery-scope.patch"
[ "$(git diff --name-only)" = src/main/java/com/google/devtools/build/lib/skyframe/SkyframeExecutor.java ]
bz build -c opt //src:bazel-dev
install -m 755 bazel-bin/src/bazel-dev "$work/bins/after"
bz clean --expunge
sha256sum "$work"/bins/*
if cmp -s "$work/bins/before" "$work/bins/after"; then echo "both binaries are the same"; exit 1; fi

fetch() {
  git init -q "$1"
  git -C "$1" fetch -q --depth 1 "$2" "$3"
  git -C "$1" checkout -q FETCH_HEAD
}
if [ "$1" = real ]; then
  fetch "$work/ws" https://github.com/JetBrains/intellij-community da26d9e5b2504dab1c2a71b6eae07bf95293b452
  fetch "$work/ws/android" https://github.com/JetBrains/android 71a6542ef25f327992febe8b4cfbb5c271d3275f
  # The patch is for MSVC only and doesn't fit the newer rules_cc that Bazel master requires.
  perl -0pi -e 's/single_version_override\(\n    module_name = "rules_cc",.*?\n\)\n//s' "$work/ws/MODULE.bazel"
  if grep -q rules_cc-msvc-crt-transition "$work/ws/MODULE.bazel"; then echo "the rules_cc patch is still there"; exit 1; fi
  # The flag has this name in Bazel master.
  sed -i 's/--experimental_override_platform_cpu_name=/--override_platform_cpu_name=/' "$work/ws/common.bazelrc"
fi
df -h "$HOME"
python3 -I "$review/genquery-scope.py" "$1" "$work" "$((start + 320 * 60))"
