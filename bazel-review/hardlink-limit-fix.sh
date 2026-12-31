# Runs the tests with and without the change, then the reproduction with a build that has the change.
set -uo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ "$RUNNER_OS" = Windows ] && P=$(cygpath -m "$P")
. "$P/hardlink-limit-common.sh"
SMALL=//src/test/java/com/google/devtools/build/lib/sandbox:SmallTests
RUNNER=src/main/java/com/google/devtools/build/lib/sandbox/HardlinkSandboxedSpawnRunner.java
patch=hardlink-limit-master
[ -e "$RUNNER" ] && patch=hardlink-limit-fork
code=0
git apply "$P/$patch.patch" || exit 1
check fixed 0 HardlinkedSandboxedSpawnTest || code=1
git checkout -q -- src/main
check unfixed 1 HardlinkedSandboxedSpawnTest || code=1
git reset -q --hard && git clean -qfd src && git apply "$P/$patch.patch" || exit 1
check fixed-all 0 "" || code=1
if [ -e "$RUNNER" ]; then
  SMALL=${SMALL%:*}:HardlinkSandboxedSpawnRunnerTest
  check strategy 0 "" || code=1
fi
if [ "$RUNNER_OS" = Windows ]; then
  bz build -c opt //src:bazel.exe > build.log 2>&1 || { tail -50 build.log; echo "RESULT build failed"; exit 1; }
  cp "$(bz cquery -c opt --output=files //src:bazel.exe 2>/dev/null | tr -d '\r' | tail -1)" ../fixed.exe || exit 1
  bz shutdown
  python "$P/hardlink-limit.py" fixed-shared ../fixed.exe shared 300 || code=1
fi
echo "RESULT done exit=$code after ${SECONDS}s"
exit $code
