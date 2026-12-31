# The hub of a project without dependency groups offers what its extras need.
NAME=rules-py-project-extras
. ../bench/bazel-review/rules-py-common.sh
must_fail "does not contain symbol 'markers_without_extras'" . //uv/private/extension/tests/...
# Without the change the index has nothing that only an extra needs.
must_fail "AssertionError: \['colorama', 'pluggy', 'six'\]" e2e/cases //uv-project-extras/...
git apply "$patches/$NAME.fix.patch" || exit 1
must_pass . //uv/private/extension/... //uv/private/uv_hub/... //uv/private/uv_project/...
must_pass e2e/cases //uv-project-extras/...
grep -E '^//uv-project-extras.*(PASSED|SKIPPED)' "$log"
passed=$(grep -cE '^//uv-project-extras.*PASSED' "$log")
echo "RESULT uv-project-extras: $passed tests passed (want at least 5)"
[ "$passed" -ge 5 ] || status=1
# If the index keeps docopt, it has to build its sdist, which can't work here.
project=uv/private/uv_project/repository.bzl
sed -i.orig 's/ if it not in repository_ctx.attr.gazelle_excludes//' $project
if cmp -s $project $project.orig; then echo "RESULT the filter of the index was not found"; status=1; fi
must_fail docopt e2e/cases //uv-project-extras:gazelle_index_test
mv $project.orig $project
must_pass e2e/cases //...
finish
