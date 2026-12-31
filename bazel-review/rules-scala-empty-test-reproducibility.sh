# Two builds from scratch give the same jars.
set -eu
change=rules-scala-empty-test
. ../bench/bazel-review/rules-scala-part.sh
reproducibility
