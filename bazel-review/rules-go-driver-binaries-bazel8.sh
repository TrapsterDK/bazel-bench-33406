# rules-go-driver-binaries.sh with Bazel 8. The test starts the bazel on PATH, without .bazelversion.
set -eu
mkdir ../bazel8
curl -sfL -o ../bazel8/bazel https://github.com/bazelbuild/bazel/releases/download/8.9.0/bazel-8.9.0-linux-x86_64
chmod +x ../bazel8/bazel
PATH=$(cd ../bazel8 && pwd):$PATH
export PATH
bazel --version | grep -x "bazel 8.9.0"
. ../bench/bazel-review/rules-go-driver-binaries.sh
