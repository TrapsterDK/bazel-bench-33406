set -eu
. ../bench/bazel-review/test-then-fix.sh
t="//go/tools/builders:stdliblist_test --nocache_test_results --runs_per_test=3 --local_test_jobs=1 --test_output=errors"
run build //go/tools/builders:stdliblist_test
run test $t && echo "RESULT base passes" || echo "RESULT base FAILS"
git apply ../bench/bazel-review/rules-go-stdlib-cgo-test.patch
git apply ../bench/bazel-review/rules-go-stdlib-cgo-fix.patch
run build //go/tools/builders:stdliblist_test
run test $t && echo "RESULT change passes" || { echo "RESULT change FAILS"; exit 1; }
