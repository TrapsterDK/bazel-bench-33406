# Usage: rerun <patch> <shell and Python tests...>
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
rerun() {
  local patch=$1
  shift
  sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
  export ANDROID_HOME= ANDROID_NDK_HOME=
  mkdir -p "$shared"
  git apply "$P/../bazel-review/$patch.patch" || exit 1
  tests --sandbox_writable_path="$shared" "$@"
}
