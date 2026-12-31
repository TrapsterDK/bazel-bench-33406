source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
mkdir -p "$shared"
T=//src/test/java/com/google/devtools/build/lib/sandbox:SpawnRunnerTests
sysctl kernel.apparmor_restrict_unprivileged_userns
timed base-restricted $T --sandbox_writable_path="$shared"
bz shutdown
sudo sysctl kernel.apparmor_restrict_unprivileged_userns=0
timed base-allowed $T --sandbox_writable_path="$shared"
git apply "$P/../bazel-review/tracking-outside.patch" || exit 1
timed patch-allowed $T --sandbox_writable_path="$shared" --nocache_test_results | tee patch.log
grep -q 'RESULT patch-allowed exit=0' patch.log
