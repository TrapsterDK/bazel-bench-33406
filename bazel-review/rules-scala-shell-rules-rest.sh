set -euo pipefail
part="other commands"
drop='strict_deps_error|minimal_direct_source_deps'
count=5
. ../bench/bazel-review/rules-scala-shell-rules-part.sh
