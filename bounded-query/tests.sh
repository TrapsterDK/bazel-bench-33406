source "$(dirname "$0")/common.sh"
apply_fix
T=//src/test/java/com/google/devtools/build/lib
failed=0
for targets in "$T/buildtool:QueryIntegrationTest" "$T/query2/common:all" "$T/query2/engine:AllTests"; do
  code=0
  tests "$targets" || code=$?
  echo "RESULT $targets exit=$code"
  [ "$code" = 0 ] || failed=1
done
exit "$failed"
