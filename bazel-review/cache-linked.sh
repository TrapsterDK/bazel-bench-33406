# repo_contents_cache_test with and without cache-linked-fix.patch, with one built Bazel.
# cache-linked-mingw.patch reverts af1e33c8a38, so that Bazel builds with the MinGW toolchain.
source "$(dirname "${BASH_SOURCE[0]}")/../bazel-win/common.sh"
D=$P/../bazel-review
target=//src/test/py/bazel:repo_contents_cache_test
git apply "$D/cache-linked-mingw.patch" || exit 1
bz build "$target" || exit 1
# The time limit of the target and one attempt; two shards at a time, as the runner has 4 cores.
limits=(--test_timeout=900 --flaky_test_attempts=1 --local_test_jobs=2)
git apply "$D/cache-linked-fix.patch" || exit 1
timed with "$target" "${limits[@]}" | tee with.txt
git apply -R "$D/cache-linked-fix.patch" || exit 1
timed without "$target" "${limits[@]}" | tee without.txt
grep -h '^RESULT' with.txt without.txt
# Succeeds only if the test passes with the fix and fails without it.
grep -q '^RESULT with exit=0 ' with.txt && grep -q '^RESULT without exit=3 ' without.txt
