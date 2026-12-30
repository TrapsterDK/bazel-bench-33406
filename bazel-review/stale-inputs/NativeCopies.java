package com.google.devtools.build.lib.worker;

import static com.google.common.truth.Truth.assertThat;

import com.google.common.collect.ImmutableList;
import com.google.devtools.build.lib.vfs.Path;
import java.nio.channels.FileChannel;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.JUnit4;

/** Each worker sandbox has its own copies of the inputs. */
@RunWith(JUnit4.class)
public final class NativeCopies extends NativeInputs {
  @Test
  public void editedWorkerFileIsReplaced() throws Exception {
    assertThat(countStaleFiles(/* workerFile= */ true)).isEqualTo(0);
  }

  /** The edit follows the staging and the first read as fast as it can. */
  @Test
  public void inputEditedRightAfterStagingIsReplaced() throws Exception {
    assertThat(countStaleFiles(/* workerFile= */ false)).isEqualTo(0);
  }

  private int countStaleFiles(boolean workerFile) throws Exception {
    int stale = 0;
    for (int i = 0; i < ROUNDS; i++) {
      Path workDir = newWorkDir();
      SandboxHelper helper = createHelper(workDir, workerFile);
      WorkerExecRoot worker = newWorker(workDir);
      prepare(worker, helper);
      prepare(worker, helper);
      Path copy = workDir.getChild("input");
      edit(copy);
      prepare(worker, helper);
      if (!hasOriginalContents(copy)) {
        stale++;
      }
    }
    print(
        "FACT stale after an edit of %s: %d of %d"
            .formatted(workerFile ? "a worker file" : "an input", stale, ROUNDS));
    return stale;
  }

  @Test
  public void exclusivelyOpenWorkerFileIsKept() throws Exception {
    Path workDir = newWorkDir();
    SandboxHelper helper = createHelper(workDir, /* workerFile= */ true);
    WorkerExecRoot worker = newWorker(workDir);
    prepare(worker, helper);
    Path copy = workDir.getChild("input");
    try (FileChannel unused = openExclusively(copy)) {
      prepare(worker, helper);
    }
    assertThat(hasOriginalContents(copy)).isTrue();
  }

  private WorkerExecRoot newWorker(Path workDir) {
    return new WorkerExecRoot(
        workDir, execRoot, ImmutableList.of(), /* useInMemoryTracking= */ false);
  }

  private SandboxHelper createHelper(Path workDir, boolean workerFile) throws Exception {
    SandboxHelper helper =
        new SandboxHelper(execRoot, workDir).addAndCreateInputFile("input", "input", CONTENTS);
    return workerFile ? helper.addWorkerFile("input") : helper;
  }
}
