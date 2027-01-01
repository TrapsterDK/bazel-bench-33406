# Builds Bazel with and without the change and compares server CPU and wall time. With extra=33493 it
# compares the change with the change plus bazelbuild/bazel#33493.
set -euo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$P/prefetch-cpu-common.sh"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
out=$(cd .. && pwd)
curl -fsSL -o "$out/bazel-remote" https://github.com/buchgr/bazel-remote/releases/download/v2.6.1/bazel-remote-2.6.1-linux-amd64
echo "025d53aeb03a7fdd4a0e76262a5ae9eeee9f64d53ca510deff1c84cf3f276784  $out/bazel-remote" | sha256sum -c
chmod +x "$out/bazel-remote"
build() {
  bz build -c opt //src:bazel > build.log 2>&1 || { tail -50 build.log; echo "RESULT build $1 failed"; exit 1; }
  cp bazel-bin/src/bazel "$out/bazel-$1"
}
if [ "${extra:-}" = 33493 ]; then
  git apply "$P/prefetch-cpu.patch"
  build base
  git apply "$P/prefetch-cpu-33493.patch"
  build fix
else
  build base
  git apply "$P/prefetch-cpu.patch"
  build fix
fi
bazel shutdown
python3 "$P/prefetch-cpu.py" "$out/bazel-base" "$out/bazel-fix" "$out/bazel-remote" "$out/measure" 12
echo "RESULT done after ${SECONDS}s"
