# Compares garbage collector settings of the Bazel server on a large build. Usage: server-gc-bench.sh synthetic|real
start=$(date +%s)
set -euo pipefail
review=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
python3 -I "$review/server-gc-selftest.py"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK ANDROID_NDK_HOME ANDROID_NDK_ROOT ANDROID_NDK_LATEST_HOME
sudo swapoff -a
work=$HOME/server-gc
mkdir -p "$work/ws"
commit=0f4e2ea46c0a8bdfdcf02b4bb6f6f624c89e205e
curl -sSfL --retry 5 -o "$work/bazel" "https://storage.googleapis.com/bazel-builds/artifacts/linux/$commit/bazel"
echo "e4a9eea74e2af79fe05b7915eed64245a65af010604f1bdb3a29f50cca997ae7  $work/bazel" | sha256sum -c
chmod +x "$work/bazel"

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
else
  touch "$work/ws/MODULE.bazel"
fi
nproc
free -m
df -h "$HOME"
cat /sys/kernel/mm/transparent_hugepage/enabled
grep -m1 "model name" /proc/cpuinfo
python3 -I "$review/server-gc.py" "$1" "$work" "$((start + 280 * 60))"
