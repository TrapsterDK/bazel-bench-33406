set -euo pipefail
part="minimal deps toolchain"
keep=minimal_direct_source_deps
count=2
. ../bench/bazel-review/rules-scala-shell-rules-part.sh
