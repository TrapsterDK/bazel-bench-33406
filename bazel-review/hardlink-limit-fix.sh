# Runs the tests with and without the change. On the branch with the hard link strategy it also
# runs the reproduction, with the released build and with a build that has the change.
set -uo pipefail
P=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[ "$RUNNER_OS" = Windows ] && P=$(cygpath -m "$P")
. "$P/hardlink-limit-common.sh"
T=//src/test/java/com/google/devtools/build/lib
MAIN=src/main/java/com/google/devtools/build/lib
patch=hardlink-limit-master
[ -e "$MAIN/sandbox/HardlinkSandboxedSpawnRunner.java" ] && patch=hardlink-limit-fork
code=0
git apply "$P/$patch.patch" || exit 1

if [ "$RUNNER_OS" = Windows ]; then
  check windows-file-system 0 $T/windows:windows-tests 'WindowsFile' || code=1
  check native-file 0 //src/test/native/windows:file_test "" || code=1
  check sandbox 0 $T/sandbox:SmallTests "" || code=1
  if [ $patch = hardlink-limit-fork ]; then
    check strategy 0 $T/sandbox:HardlinkSandboxedSpawnRunnerTest "" || code=1
    bz build -c opt //src:bazel.exe > build.log 2>&1 || { tail -50 build.log; echo "RESULT build failed"; exit 1; }
    cp "$(bz cquery -c opt --output=files //src:bazel.exe 2>/dev/null | tr -d '\r' | tail -1)" ../fixed.exe || exit 1
    bz shutdown
    curl -fsSL -o ../base.exe https://github.com/devhusdk/bazel/releases/download/10.0.0-dx17/bazel-10.0.0-dx17-windows-x86_64.exe || exit 1
    # The released build must show the fault: exit 1 because of copies.
    python "$P/hardlink-limit.py" base-150 ../base.exe shared 150 | tee base.log
    grep -qE '^RESULT base-150 .*peak_copies=[1-9]' base.log || { echo "RESULT base-150 didn't show the fault"; code=1; }
    python "$P/hardlink-limit.py" fixed-150 ../fixed.exe shared 150 || code=1
    # Longer, so that most of the build runs at the limit.
    python "$P/hardlink-limit.py" fixed-300 ../fixed.exe shared 300 || code=1
  fi
else
  sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
  export ANDROID_HOME= ANDROID_NDK_HOME=
  sudo sysctl kernel.apparmor_restrict_unprivileged_userns=0 || exit 1
  check unix 0 $T/unix:UnixTests 'UnixFileSystemTest|NativePosixFilesExceptionTest' || code=1
  check unix-link-limit 0 $T/unix:UnixTests 'testCreateHardLinkAtLinkLimit' || code=1
  check sandbox 0 $T/sandbox:SmallTests "" || code=1
  check spawn-runner 0 $T/sandbox:SpawnRunnerTests "" || code=1

  # Each part of the change is needed for its test.
  spawn=$MAIN/sandbox/HardlinkedSandboxedSpawn.java
  cp $spawn ../spawn.java
  git checkout -q -- $spawn
  check old-spawn 1 $T/sandbox:SmallTests HardlinkedSandboxedSpawnTest || code=1
  sed 's/retry = false;/retry = treeDeleter.deletePendingTree();/' ../spawn.java > $spawn
  check drain-on-any-error 1 $T/sandbox:SmallTests HardlinkedSandboxedSpawnTest || code=1
  cp ../spawn.java $spawn
  cp src/main/native/unix_jni.cc ../unix_jni.cc
  git checkout -q -- src/main/native/unix_jni.cc
  check old-jni 1 $T/unix:UnixTests testCreateHardLinkAtLinkLimit || code=1
  cp ../unix_jni.cc src/main/native/unix_jni.cc

  hermetic=//src/test/shell/bazel:bazel_hermetic_sandboxing_test
  if ! check hermetic 0 $hermetic ""; then
    code=1
    git checkout -q -- src/main
    check hermetic-without-change 0 $hermetic ""
  fi
fi
echo "RESULT done exit=$code after ${SECONDS}s"
exit $code
