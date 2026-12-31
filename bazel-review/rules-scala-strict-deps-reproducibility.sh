# Two builds from scratch give the same jars.
set -eu
change=rules-scala-strict-deps
. ../bench/bazel-review/rules-scala-part.sh
reproducibility
