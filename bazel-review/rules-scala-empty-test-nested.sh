# Sourced with $part set to 0, 1, 2 or 3: a quarter of the tests that start a nested Bazel.
change=rules-scala-empty-test
. ../bench/bazel-review/rules-scala-part.sh
apply_change
nested='attr(tags, "\bresources:nested_bazel:1\b", tests(//... except //test_expect_failure/...))'
run query --keep_going --output=label "($nested) except attr(tags, \"\\bmanual\\b\", $nested)" > all.log
sort -u all.log | grep '^//' > all.txt
awk -v part="$part" 'NR % 4 == part' all.txt > part.txt
count=$(wc -l < part.txt)
echo "$count of $(wc -l < all.txt) tests"
[ "$count" -gt 0 ] || { echo "ERROR: no tests"; exit 1; }
run test --keep_going --test_output=errors --local_resources=nested_bazel=2 \
  --skip_incompatible_explicit_targets --target_pattern_file=part.txt
echo "RESULT $change, tests with a nested Bazel, part $part: passed ($count targets)"
