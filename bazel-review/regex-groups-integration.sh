# Runs the integration tests of builds without the bytes with the change, and a failing one also
# without it.
set -uo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$P/prefetch-cpu-common.sh"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
sudo sysctl kernel.apparmor_restrict_unprivileged_userns=0 || exit 1
code=0
git apply "$P/regex-groups-fix.patch" || exit 1
failures=()
for target in \
  //src/test/java/com/google/devtools/build/lib/remote:BuildWithoutTheBytesIntegrationTest \
  //src/test/java/com/google/devtools/build/lib/remote:DiskCacheIntegrationTest \
  //src/test/shell/bazel/remote:build_without_the_bytes_test; do
  check "fix ${target##*:}" 0 "$target" "" || { code=1; failures+=("$target"); }
done
git checkout -q -- src
for target in ${failures[@]+"${failures[@]}"}; do
  check "base ${target##*:}" 0 "$target" ""
done
echo "RESULT done exit=$code after ${SECONDS}s"
exit $code
