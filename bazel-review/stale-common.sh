# Sourced by stale-copies.sh and stale-links.sh: tests a fix for stale inputs in worker sandboxes.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review/stale-inputs
pkg=//src/test/java/com/google/devtools/build/lib
results=$PWD/../results.txt
: > "$results"
result() { echo "RESULT $*" | tr -d '\r' | tee -a "$results"; }
# native LABEL NAME CASE=EXPECTED...: runs the test class NAME on the file system of the runner.
# EXPECTED is pass, fail or any. A case that didn't run is BAD, except where it is skipped.
native() {
  local label=$1 name=$2 code entry line outcome expected ok
  shift 2
  tests --test_output=all --cache_test_results=no --flaky_test_attempts=1 "$pkg/worker:$name" > out.log 2>&1
  code=$?
  cat out.log
  while read -r line; do result "$label fact: $line"; done < <(sed -n 's/.*NATIVE FACT //p' out.log)
  for entry in "$@"; do
    expected=${entry#*=}
    line=$(sed -n "s/.*NATIVE CASE ${entry%%=*} //p" out.log | tr -d '\r')
    outcome=${line%% *}
    case $expected-$outcome in
      any-pass | any-fail | pass-pass | fail-fail) ok=good ;;
      *-skip) ok=skipped ;;
      *) ok=BAD ;;
    esac
    result "$label ${entry%%=*} expected=$expected $ok: ${line:-did not run, exit=$code}"
  done
}
# stale NAME: uses the patches NAME-before and NAME-fix and the cases in before and after.
stale() {
  local class=$1 name=$2 code ok=good
  local dir=src/test/java/com/google/devtools/build/lib/worker
  git apply "$D/$name-before.patch" || exit 1
  cp "$D/NativeInputs.java" "$D/$class.java" $dir/ || exit 1
  sed "s/@NAME@/$class/g" "$D/BUILD.in" >> $dir/BUILD
  native before "$class" "${facts[@]}" "${before[@]}"
  git apply "$D/$name-fix.patch" || exit 1
  native after "$class" "${facts[@]}" "${after[@]}"
  tests $pkg/worker:WorkerTests $pkg/sandbox:SmallTests
  code=$?
  [ $code = 0 ] || ok=BAD
  result "after WorkerTests and sandbox SmallTests exit=$code expected=0 $ok"
  echo "==== all results"
  cat "$results"
  ! grep -q ' BAD' "$results"
}
facts=(
  exclusivelyOpenFileCanOnlyBeStatted=pass
  editWithSameSizeAndModificationTimeChangesTheChangeTime=pass
  linkAndUnlink=pass
  editAfterTimestampIsNotBeforeIt=pass
)
