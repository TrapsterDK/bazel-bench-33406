#!/bin/bash
# Runs DownloaderTest with the fix, then the new test without it, which must fail on Windows only.
set -uo pipefail
export MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*'
target=//tests/com/github/bazelbuild/rules_jvm_external/resolver/maven:DownloaderTest
name=pomOfArtifactWithoutJarIsRequestedWithForwardSlashes
failed=0
if bazel test --noannounce_rc --test_output=all "$target" > after.log 2>&1; then echo "RESULT with the fix: passes"; else echo "RESULT with the fix: fails"; failed=1; fi
grep -E '^OK \(|^Tests run|^[0-9]+\) |AssertionError|^ERROR|^//tests' after.log | cut -c1-400
[ "$failed" = 0 ] || tail -80 after.log

git apply -R <<'PATCH' || { echo "RESULT cannot revert the fix"; exit 1; }
diff --git a/private/tools/java/com/github/bazelbuild/rules_jvm_external/resolver/remote/Downloader.java b/private/tools/java/com/github/bazelbuild/rules_jvm_external/resolver/remote/Downloader.java
index c054d62..c683433 100644
--- a/private/tools/java/com/github/bazelbuild/rules_jvm_external/resolver/remote/Downloader.java
+++ b/private/tools/java/com/github/bazelbuild/rules_jvm_external/resolver/remote/Downloader.java
@@ -33,7 +33,6 @@ import java.nio.file.AtomicMoveNotSupportedException;
 import java.nio.file.FileAlreadyExistsException;
 import java.nio.file.Files;
 import java.nio.file.Path;
-import java.nio.file.Paths;
 import java.util.Collection;
 import java.util.LinkedHashSet;
 import java.util.Map;
@@ -100,9 +99,7 @@ public class Downloader {
     }
 
     // Are we dealing with a packaging dep? Download the `pom.xml` and check
-    String originalTarget = coords.toRepoPath();
-    String pomName = String.format("%s-%s.pom", coords.getArtifactId(), coords.getVersion());
-    String pom = Paths.get(originalTarget).getParent().resolve(pomName).toString();
+    String pom = coords.setExtension("pom").setClassifier("").toRepoPath();
 
     DownloadResult pomResult = performDownload(coords, pom);
     if (pomResult == null) {
PATCH
bazel test --noannounce_rc --test_output=all "--test_filter=$name" "$target" > before.log 2>&1; rc=$?
grep -E '^OK \(|^Tests run|^[0-9]+\) |AssertionError|^ERROR|^//tests' before.log | cut -c1-400
if [ "${RUNNER_OS:-}" = Windows ]; then
  if [ "$rc" = 3 ] && grep -q 'AssertionError: expected:.*\\pom-only-1.0.pom' before.log; then
    echo "RESULT without the fix: fails with backslashes, as expected"
  else
    echo "RESULT without the fix: exit $rc, expected a failure with backslashes"; tail -80 before.log; failed=1
  fi
else
  echo "RESULT without the fix: exit $rc"
  [ "$rc" = 0 ] || failed=1
fi
echo "RESULT failed=$failed"; exit $failed
