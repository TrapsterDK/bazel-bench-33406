# Runs the tests of the touched code with the change, and a failing one also without it.
set -uo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ "$RUNNER_OS" = Windows ] && P=$(cygpath -m "$P")
. "$P/prefetch-cpu-common.sh"
T=//src/test/java/com/google/devtools/build/lib
code=0
patch=prefetch-cpu
[ "$RUNNER_OS" = Windows ] && patch=prefetch-cpu-win
git apply "$P/$patch.patch" || exit 1
targets=("$T/remote:RemoteTests")
if [ "$RUNNER_OS" = Linux ]; then
  sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
  export ANDROID_HOME= ANDROID_NDK_HOME=
  sudo sysctl kernel.apparmor_restrict_unprivileged_userns=0 || exit 1
  targets+=(
    "$T/skyframe/rewinding:RewindingTest"
    "$T/remote:DiskCacheIntegrationTest"
    "$T/remote:RemoteModuleIntegrationTest"
    "$T/remote:BuildWithoutTheBytesIntegrationTest"
    //src/test/py/bazel:remote_repo_contents_cache_test
    //src/test/py/bazel:remote_repo_contents_cache_rewinding_test
    //src/test/shell/bazel/remote:build_without_the_bytes_test
  )
fi
failed_targets=()
for target in "${targets[@]}"; do
  check "fix ${target##*:}" 0 "$target" "" || { code=1; failed_targets+=("$target"); }
done
if [ "$RUNNER_OS" = Linux ]; then
  git checkout -q -- src
  for target in ${failed_targets[@]+"${failed_targets[@]}"}; do
    check "base ${target##*:}" 0 "$target" ""
  done
fi
echo "RESULT done exit=$code after ${SECONDS}s"
exit $code
