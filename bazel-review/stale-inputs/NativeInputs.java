package com.google.devtools.build.lib.worker;

import static com.google.common.truth.Truth.assertThat;
import static java.nio.charset.StandardCharsets.ISO_8859_1;
import static org.junit.Assert.assertThrows;
import static org.junit.Assume.assumeTrue;

import com.google.devtools.build.lib.actions.FileArtifactValue;
import com.google.devtools.build.lib.sandbox.SandboxHelpers;
import com.google.devtools.build.lib.sandbox.SandboxHelpers.SandboxInputs;
import com.google.devtools.build.lib.sandbox.SynchronousTreeDeleter;
import com.google.devtools.build.lib.testutil.TestUtils;
import com.google.devtools.build.lib.unix.UnixFileSystem;
import com.google.devtools.build.lib.util.OS;
import com.google.devtools.build.lib.vfs.DigestHashFunction;
import com.google.devtools.build.lib.vfs.DigestUtils;
import com.google.devtools.build.lib.vfs.FileStatus;
import com.google.devtools.build.lib.vfs.FileSystem;
import com.google.devtools.build.lib.vfs.FileSystemUtils;
import com.google.devtools.build.lib.vfs.Path;
import com.google.devtools.build.lib.vfs.PathFragment;
import com.google.devtools.build.lib.vfs.SymlinkTargetType;
import com.google.devtools.build.lib.windows.WindowsFileSystem;
import com.sun.nio.file.ExtendedOpenOption;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.channels.FileChannel;
import java.nio.file.Files;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.FileTime;
import java.util.Arrays;
import java.util.UUID;
import org.junit.After;
import org.junit.AssumptionViolatedException;
import org.junit.Before;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TestWatcher;
import org.junit.runner.Description;

/** What the worker sandbox relies on, on the real file system. Prints a NATIVE line per test. */
public abstract class NativeInputs {
  protected static final int ROUNDS = 100;
  protected static final String CONTENTS = "contents";
  private static final String EDITED = "modified";

  protected final FileSystem fileSystem =
      OS.getCurrent() == OS.WINDOWS
          ? new WindowsFileSystem(DigestHashFunction.SHA256, /* createSymbolicLinks= */ false) {
            @Override
            public byte[] getDigest(PathFragment path) throws IOException {
              countRead(path);
              return super.getDigest(path);
            }
          }
          : new CopyingUnixFileSystem();
  protected Path root;
  protected Path execRoot;

  /** How often a file was read for its digest, except for the original inputs. */
  protected int reads = 0;

  @Rule
  public final TestWatcher printer =
      new TestWatcher() {
        @Override
        protected void succeeded(Description test) {
          print("CASE " + test.getMethodName() + " pass");
        }

        @Override
        protected void failed(Throwable e, Description test) {
          print("CASE " + test.getMethodName() + " fail " + e.toString().replaceAll("\\s+", " "));
        }

        @Override
        protected void skipped(AssumptionViolatedException e, Description test) {
          print("CASE " + test.getMethodName() + " skip");
        }
      };

  @Before
  public void setUpDirectories() throws IOException {
    DigestUtils.configureCache(/* maximumSize= */ 1000);
    root = newDirectory();
    execRoot = root.getChild("workspace");
    execRoot.createDirectory();
  }

  @After
  public void disableDigestCache() {
    DigestUtils.configureCache(/* maximumSize= */ 0);
  }

  @Test
  public void exclusivelyOpenFileCanOnlyBeStatted() throws Exception {
    Path file = newFile("file");
    FileStatus before = file.stat();
    long changeTime = before.getLastChangeTimeNanos();
    try (FileChannel unused = openExclusively(file)) {
      FileStatus stat = file.statIfFound();
      assertThat(stat).isNotNull();
      assertThat(stat.getSize()).isEqualTo(before.getSize());
      assertThat(stat.getLastModifiedTimeNanos()).isEqualTo(before.getLastModifiedTimeNanos());
      assertThat(stat.getLastChangeTimeNanos()).isEqualTo(changeTime);
      print("FACT exclusively open, read: " + assertThrows(IOException.class, file::getDigest));
      print("FACT exclusively open, delete: " + assertThrows(IOException.class, file::delete));
      print("FACT exclusively open, hard link: " + tryToLink(file));
    }
    assertThat(FileSystemUtils.readContent(file, ISO_8859_1)).isEqualTo(CONTENTS);
  }

  private String tryToLink(Path file) {
    try {
      file.createHardLink(root.getChild("link"));
      return "created";
    } catch (IOException e) {
      return e.toString();
    }
  }

  @Test
  public void editWithSameSizeAndModificationTimeChangesTheChangeTime() throws Exception {
    Path file = newFile("file");
    long before = changeTime(file);
    waitForClock();
    edit(file);
    long after = changeTime(file);
    print("FACT change time after such an edit: +" + (after - before) + " ns");
    assertThat(after).isGreaterThan(before);
  }

  /** Only prints, since the fix works in either case. */
  @Test
  public void linkAndUnlink() throws Exception {
    Path file = newFile("file");
    long created = changeTime(file);
    waitForClock();
    Path link = root.getChild("link");
    file.createHardLink(link);
    long linked = changeTime(file);
    waitForClock();
    link.delete();
    long unlinked = changeTime(file);
    print("FACT change time after a new hard link: +" + (linked - created) + " ns");
    print("FACT change time after a deleted hard link: +" + (unlinked - linked) + " ns");
  }

  /** An edit after the timestamp must get times that are not before it. */
  @Test
  public void editAfterTimestampIsNotBeforeIt() throws Exception {
    int notBeforeTimestamp = 0;
    int sameChangeTime = 0;
    int missed = 0;
    int early = 0;
    long smallestStep = Long.MAX_VALUE;
    for (int i = 0; i < 20 * ROUNDS; i++) {
      Path file = newFile("file" + i);
      long before = changeTime(file);
      long timestamp = SandboxHelpers.takeContentMapTimestamp(root);
      write(file, EDITED);
      long after = changeTime(file);
      long modificationTime = file.stat().getLastModifiedTimeNanos();
      write(file, CONTENTS);
      long afterNextEdit = changeTime(file);
      if (before >= timestamp) {
        notBeforeTimestamp++;
      }
      if (after < timestamp || modificationTime < timestamp) {
        early++;
      }
      if (before < timestamp && after == before) {
        missed++;
      }
      if (afterNextEdit == after) {
        sameChangeTime++;
      } else {
        smallestStep = Math.min(smallestStep, Math.abs(afterNextEdit - after));
      }
    }
    print(
        ("FACT %d rounds: file not before the timestamp %d, two edits with one change time %d,"
                + " smallest step %d ns, edit before the earlier timestamp %d, missed edits %d")
            .formatted(
                20 * ROUNDS, notBeforeTimestamp, sameChangeTime, smallestStep, early, missed));
    assertThat(early).isEqualTo(0);
    assertThat(missed).isEqualTo(0);
  }

  private void countRead(PathFragment path) {
    if (!path.startsWith(execRoot.asFragment())) {
      reads++;
    }
  }

  protected static void print(String line) {
    System.err.println("NATIVE " + line);
  }

  private Path newDirectory() throws IOException {
    Path dir = fileSystem.getPath(TestUtils.tmpDir()).getChild(UUID.randomUUID().toString());
    dir.createDirectoryAndParents();
    return dir;
  }

  private Path newFile(String name) throws IOException {
    Path file = root.getChild(name);
    FileSystemUtils.writeContentAsLatin1(file, CONTENTS);
    return file;
  }

  /** A sandbox directory for {@link WorkerExecRoot}, which deletes the parent directory. */
  protected Path newWorkDir() {
    return root.getRelative(UUID.randomUUID() + "/execroot/__main__");
  }

  protected static void prepare(WorkerExecRoot workerExecRoot, SandboxHelper helper)
      throws Exception {
    SandboxInputs inputs = helper.getSandboxInputs();
    workerExecRoot.createFileSystem(
        helper.getWorkerFiles(),
        inputs.withInputMetadata(
            input -> {
              Path file = inputs.getFiles().get(input);
              return file == null ? null : FileArtifactValue.createForTesting(file);
            }),
        helper.getSandboxOutputs(),
        new SynchronousTreeDeleter());
  }

  protected static boolean hasOriginalContents(Path file) throws IOException {
    return Arrays.equals(FileSystemUtils.readContent(file), CONTENTS.getBytes(ISO_8859_1));
  }

  /** Edits the file in place, but keeps its size and modification time. */
  protected static void edit(Path file) throws IOException {
    java.nio.file.Path nioPath = nioPath(file);
    long size = Files.size(nioPath);
    FileTime modificationTime = Files.getLastModifiedTime(nioPath);
    file.setWritable(true);
    write(file, EDITED);
    Files.setLastModifiedTime(nioPath, modificationTime);
    assertThat(Files.size(nioPath)).isEqualTo(size);
    assertThat(Files.getLastModifiedTime(nioPath)).isEqualTo(modificationTime);
  }

  private static void write(Path file, String contents) throws IOException {
    try (RandomAccessFile out = new RandomAccessFile(nioPath(file).toFile(), "rw")) {
      out.write(contents.getBytes(ISO_8859_1));
    }
  }

  /** Opens the file like a Windows program that doesn't share it. */
  protected static FileChannel openExclusively(Path file) throws IOException {
    assumeTrue(OS.getCurrent() == OS.WINDOWS);
    return FileChannel.open(
        nioPath(file),
        StandardOpenOption.READ,
        ExtendedOpenOption.NOSHARE_READ,
        ExtendedOpenOption.NOSHARE_WRITE,
        ExtendedOpenOption.NOSHARE_DELETE);
  }

  private static java.nio.file.Path nioPath(Path file) {
    return java.nio.file.Path.of(file.getPathString());
  }

  private static long changeTime(Path file) throws IOException {
    return file.stat().getLastChangeTimeNanos();
  }

  /** Lets a coarse file system clock move on. */
  protected static void waitForClock() throws InterruptedException {
    Thread.sleep(50);
  }

  /** Copies files instead of creating symlinks, to try these tests on Linux. */
  private final class CopyingUnixFileSystem extends UnixFileSystem {
    CopyingUnixFileSystem() {
      super(DigestHashFunction.SHA256, /* hashAttributeName= */ "");
    }

    @Override
    public byte[] getDigest(PathFragment path) throws IOException {
      countRead(path);
      return super.getDigest(path);
    }

    @Override
    public void createSymbolicLink(
        PathFragment linkPath, PathFragment target, SymlinkTargetType type) throws IOException {
      Path source = getPath(linkPath.getParentDirectory().getRelative(target));
      Path link = getPath(linkPath);
      FileSystemUtils.copyFile(source, link);
      link.setLastModifiedTimeNanos(source.getLastModifiedTimeNanos());
    }

    @Override
    public boolean supportsSymbolicLinksNatively(PathFragment path) {
      return false;
    }
  }
}
