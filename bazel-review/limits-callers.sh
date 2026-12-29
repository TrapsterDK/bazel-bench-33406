# Tests of the code that calls the repo contents cache, and of the idle tasks of failed commands.
source "$(dirname "${BASH_SOURCE[0]}")/limits-common.sh"
j=//src/test/java/com/google/devtools/build/lib
module=$j/bazel:BazelRepositoryModuleTest
fetch="$j/bazel/repository:RepositoryTests --test_filter=RepositoryDelegatorTest"
download="$j/bazel/repository/downloader:DownloaderTestSuite --test_filter=HttpDownloaderTest"
dispatcher="$j/runtime:RuntimeTests --test_filter=BlazeCommandDispatcherTest"
check all-fixes 0 $module
check all-fixes 0 $fetch
check all-fixes 0 $download
check all-fixes 0 $dispatcher
without idle-task-added-after-lock $module
without no-check-before-fetch $fetch
without no-check-before-download $download
without no-check-after-download $download
without invalid-options-keep-idle-tasks $dispatcher
# limits-python.sh tests the sixth.
for site in 1 2 3 4 5; do
  without early-exit-$site $dispatcher
done
finish
