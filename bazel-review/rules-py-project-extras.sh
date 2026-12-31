# The hub of a project without dependency groups offers what its extras need.
NAME=rules-py-project-extras
. ../bench/bazel-review/rules-py-common.sh
must_fail "does not contain symbol '(installs_only_extras_need|markers_without_extras)'" . //uv/private/extension/tests/...
# On the base the hub has no package that only an extra needs.
must_fail 'no such package .*//packaging' e2e/cases //uv-project-extras:test
git apply "$patches/$NAME.fix.patch" || exit 1
# With the snapshots of the generated files.
must_pass . //uv/private/extension/... //uv/private/uv_hub/... //uv/private/uv_project/...
must_pass e2e/cases //uv-project-extras/...
grep -E '^//uv-project-extras.*(PASSED|SKIPPED)' "$log"
passed=$(grep -cE '^//uv-project-extras.*PASSED' "$log")
echo "RESULT uv-project-extras: $passed tests passed (want 5)"
[ "$passed" = 5 ] || status=1
# Without the filter the index has the packages that only an extra needs.
project=uv/private/uv_project/repository.bzl
sed -i.orig 's/ if it not in repository_ctx.attr.gazelle_excludes//' $project
if cmp -s $project $project.orig; then echo "RESULT the filter of the index was not found"; status=1; fi
must_fail "AssertionError: \['colorama', 'iniconfig', 'packaging', 'pluggy', 'six'\]" e2e/cases //uv-project-extras:gazelle_index_test
mv $project.orig $project
# This repository runs these on Linux only. They include the snapshots of e2e/cases.
[ "$RUNNER_OS" != Linux ] || must_pass e2e/cases //...
finish
