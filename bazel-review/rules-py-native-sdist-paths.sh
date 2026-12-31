# The compiler wrappers of native sdist builds map machine paths out of the output.
NAME=rules-py-native-sdist-paths
. ../bench/bazel-review/rules-py-common.sh
must_fail 'build_helper_test.*FAILED' . //uv/private/pep517_whl/tests:build_helper_test
git apply "$patches/$NAME.fix.patch" || exit 1
must_pass . //uv/private/pep517_whl/...
# Real native sdists.
must_pass e2e/cases //uv-build-graph/... //uv-sdist-native-build/... //uv-sdist-cc-deps/... //uv-sdist-mpicc/... //uv-sdist-fallback/... //uv-sdist-jdk-build/...
finish
