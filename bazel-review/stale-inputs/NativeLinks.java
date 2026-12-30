package com.google.devtools.build.lib.worker;

import static com.google.common.truth.Truth.assertThat;

import com.google.common.collect.ImmutableList;
import com.google.devtools.build.lib.vfs.Path;
import java.io.IOException;
import java.nio.channels.FileChannel;
import org.junit.Before;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.JUnit4;

/** The worker sandboxes have hard links to one copy of each input. */
@RunWith(JUnit4.class)
public final class NativeLinks extends NativeInputs {
  private WorkerInputStore store;

  @Before
  public void createStore() {
    store = new WorkerInputStore(root.getChild("store"));
  }

  @Test
  public void editReachesNoOtherWorker() throws Exception {
    int stale = 0;
    for (int i = 0; i < ROUNDS; i++) {
      store = new WorkerInputStore(root.getChild("store" + i));
      TestWorker first = new TestWorker();
      TestWorker second = new TestWorker();
      first.prepare();
      waitForClock();
      edit(first.input);
      second.prepare();
      if (!hasOriginalContents(second.input)) {
        stale++;
      }
    }
    print("FACT stale for another worker: %d of %d".formatted(stale, ROUNDS));
    assertThat(stale).isEqualTo(0);
  }

  @Test
  public void editFailsTheRequest() throws Exception {
    int unnoticed = 0;
    for (int i = 0; i < ROUNDS; i++) {
      store = new WorkerInputStore(root.getChild("store" + i));
      TestWorker worker = new TestWorker();
      worker.prepare();
      waitForClock();
      edit(worker.input);
      try {
        worker.copyOutputs();
        unnoticed++;
      } catch (IOException e) {
        assertThat(e).hasMessageThat().contains("was modified during execution");
      }
    }
    print("FACT edits unnoticed after the request: %d of %d".formatted(unnoticed, ROUNDS));
    assertThat(unnoticed).isEqualTo(0);
  }

  @Test
  public void editReachesNoLaterRequest() throws Exception {
    int stale = 0;
    for (int i = 0; i < ROUNDS; i++) {
      store = new WorkerInputStore(root.getChild("store" + i));
      TestWorker worker = new TestWorker();
      worker.prepare();
      waitForClock();
      edit(worker.input);
      worker.prepare();
      if (!hasOriginalContents(worker.input)) {
        stale++;
      }
    }
    print("FACT stale for the next request: %d of %d".formatted(stale, ROUNDS));
    assertThat(stale).isEqualTo(0);
  }

  /**
   * Only prints: an edit in the clock tick of a new link that sets the modification time back is
   * the known gap.
   */
  @Test
  public void editRightAfterNewLink() throws Exception {
    int stale = 0;
    for (int i = 0; i < 10 * ROUNDS; i++) {
      store = new WorkerInputStore(root.getChild("store" + i));
      TestWorker worker = new TestWorker();
      worker.prepare();
      edit(worker.input);
      worker.prepare();
      if (!hasOriginalContents(worker.input)) {
        stale++;
      }
    }
    print("FACT stale after an edit right after the link: %d of %d".formatted(stale, 10 * ROUNDS));
  }

  @Test
  public void linksOfTheStoreCauseNoReads() throws Exception {
    TestWorker first = new TestWorker();
    first.prepare();
    TestWorker second = new TestWorker();
    waitForClock();
    reads = 0;
    for (int i = 0; i < ROUNDS; i++) {
      second.prepare();
      first.copyOutputs();
      second.prepareWithoutInput();
      first.prepare();
    }
    print("FACT reads for %d new and %d deleted links: %d".formatted(ROUNDS, ROUNDS, reads));
    assertThat(reads).isEqualTo(0);
  }

  @Test
  public void workerKeepsInputThatItHasOpenExclusively() throws Exception {
    TestWorker worker = new TestWorker();
    worker.prepare();
    changeChangeTime(worker.input);
    try (FileChannel unused = openExclusively(worker.input)) {
      worker.copyOutputs();
      worker.prepare();
    }
    assertThat(hasOriginalContents(worker.input)).isTrue();
  }

  @Test
  public void newWorkerCanReadInputThatAnotherOneHasOpenExclusively() throws Exception {
    TestWorker first = new TestWorker();
    first.prepare();
    changeChangeTime(first.input);
    TestWorker second = new TestWorker();
    try (FileChannel unused = openExclusively(first.input)) {
      second.prepare();
      assertThat(hasOriginalContents(second.input)).isTrue();
    }
  }

  /** Only prints: the store doesn't read a file again whose change time it knows. */
  @Test
  public void exclusivelyOpenInputWithKnownChangeTime() throws Exception {
    TestWorker first = new TestWorker();
    first.prepare();
    TestWorker second = new TestWorker();
    try (FileChannel unused = openExclusively(first.input)) {
      String result;
      try {
        second.prepare();
        result = hasOriginalContents(second.input) ? "readable" : "stale";
      } catch (IOException e) {
        result = e.toString();
      }
      print("FACT input that the only other worker has open exclusively: " + result);
    }
  }

  /** Adds a link that isn't from the store, so the file has to be read again. */
  private void changeChangeTime(Path file) throws Exception {
    waitForClock();
    long before = file.stat().getLastChangeTimeNanos();
    file.createHardLink(root.getChild("foreign link"));
    assertThat(file.stat().getLastChangeTimeNanos()).isGreaterThan(before);
  }

  private final class TestWorker {
    private final SandboxHelper helper;
    private final SandboxHelper helperWithoutInput;
    private final WorkerExecRoot workerExecRoot;
    final Path input;

    TestWorker() throws IOException {
      Path workDir = newWorkDir();
      input = workDir.getChild("input");
      helper =
          new SandboxHelper(execRoot, workDir).addAndCreateInputFile("input", "input", CONTENTS);
      helperWithoutInput = new SandboxHelper(execRoot, workDir);
      workerExecRoot =
          new WorkerExecRoot(
              workDir, execRoot, ImmutableList.of(), /* useInMemoryTracking= */ false, store);
    }

    void prepare() throws Exception {
      NativeInputs.prepare(workerExecRoot, helper);
    }

    void prepareWithoutInput() throws Exception {
      NativeInputs.prepare(workerExecRoot, helperWithoutInput);
    }

    void copyOutputs() throws Exception {
      workerExecRoot.copyOutputs(execRoot, helper.getSandboxOutputs());
    }
  }
}
