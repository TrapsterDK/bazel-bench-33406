# Sourced with $version set: rules-go-driver-binaries.sh with that Bazel. The test starts the bazel
# on PATH, and the release binary ignores .bazelversion.
mkdir ../bazel-release
curl -sfL -o ../bazel-release/bazel "https://github.com/bazelbuild/bazel/releases/download/$version/bazel-$version-linux-x86_64"
chmod +x ../bazel-release/bazel
PATH=$(cd ../bazel-release && pwd):$PATH
export PATH
bazel --version | grep -x "bazel $version"
. ../bench/bazel-review/rules-go-driver-binaries.sh
