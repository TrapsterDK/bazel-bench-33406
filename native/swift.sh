set -euo pipefail
bazel test --keep_going "$@"
