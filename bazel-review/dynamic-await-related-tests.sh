source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
git apply "$P/../bazel-review/dynamic-await.patch" || exit 1
java=//src/test/java/com/google/devtools/build/lib
tests $java/dynamic:all $java/remote:BuildWithoutTheBytesIntegrationTest //src/test/shell/integration:execution_strategies_test
