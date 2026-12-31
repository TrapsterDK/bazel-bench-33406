# Windows tests of the change on 72db11e81b8, with and without its two halves.
set -uo pipefail
P=$(cygpath -m "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)")
. "$P/hardlink-limit-common.sh"
T=//src/test/java/com/google/devtools/build/lib
MAIN=src/main/java/com/google/devtools/build/lib
code=0
git apply "$P/hardlink-limit-72db11e81b8.patch" || { echo "RESULT patch failed"; exit 1; }

check windows-file-system 0 $T/windows:windows-tests 'WindowsFile' || code=1
check link-limit 0 $T/windows:windows-tests 'testCreateHardLinkAtLinkLimit' || code=1
check native-file 0 //src/test/native/windows:file_test "" || code=1
check sandbox 0 $T/sandbox:SmallTests "" || code=1

# Each part of the change is needed for its test. The patch isn't in the index, so checkout undoes it.
cp $MAIN/windows/WindowsFileSystem.java ../fs.java
git checkout -q -- $MAIN/windows/WindowsFileSystem.java
check old-file-system 1 $T/windows:windows-tests 'testCreateHardLinkAtLinkLimit' || code=1
cp ../fs.java $MAIN/windows/WindowsFileSystem.java
git checkout -q -- $MAIN/sandbox/HardlinkedSandboxedSpawn.java
check old-spawn 1 $T/sandbox:SmallTests HardlinkedSandboxedSpawnTest || code=1
echo "RESULT done exit=$code after ${SECONDS}s"
exit $code
