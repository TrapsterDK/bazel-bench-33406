set -euo pipefail
. ../bench/bazel-review/test-then-fix.sh
for version in 7.x 8.x 9.x; do
  export USE_BAZEL_VERSION=$version
  echo "== Bazel $version"
  fails_then_passes d-data-runfiles //d/tests/data_runfiles/... "the runfiles of the data target are missing"
  run test --test_output=errors //...
  bazel $startup shutdown
  git reset -q --hard
  git clean -fdq d
done
