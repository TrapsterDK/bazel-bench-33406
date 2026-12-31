# Builds the commit on top of #33406's head and runs the sandbox tests on Linux.
set -u
D=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/source-dir-links
want=c65e89f0ad111d0a5c4e84f50802f646749311fa
git apply --index "$D/commit.patch" || exit 1
got=$(git write-tree)
echo "RESULT base $(git rev-parse HEAD), tree $got"
if [ "$got" != "$want" ]; then echo "RESULT FAIL: the tree is not $want"; exit 1; fi

sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
export ANDROID_HOME= ANDROID_NDK_HOME=
# Ubuntu 24.04 blocks the user namespaces that linux-sandbox needs.
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
flags=(--noannounce_rc --color=no --curses=no --show_progress_rate_limit=60 --verbose_failures)

bazel build "${flags[@]}" //src:bazel_nojdk
build=$?
echo "RESULT build of //src:bazel_nojdk: exit=$build"

java=//src/test/java/com/google/devtools/build/lib
bazel test "${flags[@]}" --keep_going --build_tests_only --test_output=errors \
  "$java/sandbox/..." "$java/bazel/rules:BazelStrategyModuleTest" > out.log 2>&1
code=$?
cat out.log
echo "RESULT tests: exit=$code"
grep -E '^//src.* (PASSED|FAILED|TIMEOUT|FLAKY|NO STATUS|SKIPPED)|^Executed ' out.log | tr -s ' ' | sed 's/^/RESULT /'

logs=$(bazel info "${flags[@]}" bazel-testlogs)/src/test/java/com/google/devtools/build/lib
zero=0
for t in sandbox/SmallTests sandbox/SpawnRunnerTests sandbox/HardlinkSandboxedSpawnRunnerTest \
  sandbox/cgroups/VirtualCgroupTest bazel/rules/BazelStrategyModuleTest; do
  n=$(grep -ohE '^OK \([0-9]+ test' "$logs/$t/test.log" | grep -oE '[0-9]+' || echo 0)
  echo "RESULT $t: $n tests OK"
  [ "$n" -gt 0 ] || zero=1
  [ "$t" != sandbox/HardlinkSandboxedSpawnRunnerTest ] || [ "$n" = 11 ] || zero=1
done
if [ $build = 0 ] && [ $code = 0 ] && [ $zero = 0 ]; then echo "RESULT PASS"; else echo "RESULT FAIL"; exit 1; fi
