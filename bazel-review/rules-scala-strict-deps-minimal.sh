# Strict deps with the ast method: the toolchain that uses it.
set -eu
change=rules-scala-strict-deps
. ../bench/bazel-review/rules-scala-part.sh
apply_change
# The CI of the project builds the tree with this toolchain, which uses strict deps with the ast method.
run build --keep_going --build_tag_filters=-skip-toolchain-sweep --extra_toolchains=//scala:minimal_direct_source_deps -- //test/...
echo "RESULT $change, minimal toolchain: passed"
