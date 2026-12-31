# Strict deps with the ast method: run the tests with the toolchain that uses it.
set -euo pipefail
change=rules-scala-strict-deps
. ../bench/bazel-review/rules-scala-part.sh
. ../bench/bazel-review/rules-scala-sweep.sh
apply_change
sweep //scala:minimal_direct_source_deps
