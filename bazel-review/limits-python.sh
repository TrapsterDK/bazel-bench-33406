# The integration tests, first all of them, then each new one without its fix.
source "$(dirname "${BASH_SOURCE[0]}")/limits-common.sh"
t=//src/test/py/bazel:repo_contents_cache_test
f=--test_filter=RepoContentsCacheTest
g=testGc_minFreeSpace
check all-fixes 0 $t --test_sharding_strategy=explicit
without early-exit-6 $t $f.${g}_afterOptionParsingFailed
# The previous version of that test passes without the fix.
git apply "$D/limits-old-test.patch" && python3 "$D/limits-mutate.py" early-exit-6 &&
  check early-exit-6-with-the-old-test 0 $t $f.${g}_afterTheRepoOfAStarlarkFlagWasNotFetched
git checkout -q -- src
without no-idle-task $t $f.$g
without no-checks-during-command $t $f.${g}_duringCommand
without links-not-released $t $f.${g}_deletesEntriesOfReposThatNoLongerExist
without values-kept $t $f.${g}_keepsTheEntryOfARepoThatCameBack
git apply "$D/limits-worker.patch" &&
  check workers-not-restarted 3 $t $f.testWorkerRestartedAfterTheDiskWasLow
git checkout -q -- src
finish
