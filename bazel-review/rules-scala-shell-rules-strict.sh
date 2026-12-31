set -euo pipefail
part="strict deps toolchain"
keep=strict_deps_error
count=2
. ../bench/bazel-review/rules-scala-shell-rules-part.sh
