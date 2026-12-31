# Sourced after $change is set: thirdparty <targets...> runs the tests of //third_party/... for a Scala version each.
. ../bench/bazel-review/rules-scala-part.sh
thirdparty() {
  apply_change
  run test --keep_going --test_output=all --local_resources=nested_bazel=1 "${@/#///test_thirdparty_version:}" | tee thirdparty.log
  local count=$(grep -Ec '^//test_thirdparty_version.* PASSED' thirdparty.log || true)
  [ "$count" = $# ] || { echo "ERROR: $count of $# ran"; exit 1; }
  echo "RESULT $change, //third_party/... with $*: passed"
}
