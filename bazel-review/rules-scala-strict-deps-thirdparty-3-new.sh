# Strict deps with the ast method: the tests of //third_party/... per Scala version.
set -euo pipefail
change=rules-scala-strict-deps
. ../bench/bazel-review/rules-scala-thirdparty.sh
thirdparty scala_3_9_0 scala_3_10_1
