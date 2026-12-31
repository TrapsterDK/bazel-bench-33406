. ../bench/bazel-review/rules-kotlin-common.sh
use
code=0
t --keep_going //src/... //docs/... || code=$?
examples || code=$?
echo "RESULT base: exit $code"
