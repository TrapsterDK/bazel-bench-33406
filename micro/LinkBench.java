// Creation and deletion cost per file of hard links, copies and symlinks, through the same JDK
// calls Bazel uses: Files.createLink (JavaIoFileSystem.createFSDependentHardLink) for links, and
// Files.copy(REPLACE_EXISTING, COPY_ATTRIBUTES) (FileSystemUtils.copyFile) for the copy fallback.
//
// Usage: java LinkBench.java <workDir> <out.tsv> <rounds> <cases> <arms> <label>
//   cases: comma-separated <bytes>x<count>, e.g. 1024x1000,1048576x10000
//   arms:  comma-separated subset of link,copy,symlink
//
// Each case stages <count> distinct source files into an empty directory, then deletes the staged
// entries one by one with Files.delete. Arm order rotates every round so that no arm always runs
// first or last.
import static java.nio.file.StandardCopyOption.COPY_ATTRIBUTES;
import static java.nio.file.StandardCopyOption.REPLACE_EXISTING;

import java.io.IOException;
import java.io.OutputStream;
import java.io.PrintWriter;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.Map;
import java.util.Random;
import java.util.TreeMap;
import java.util.stream.Stream;

public class LinkBench {
  record Case(long size, int count) {}

  public static void main(String[] a) throws Exception {
    Path work = Paths.get(a[0]);
    Path out = Paths.get(a[1]);
    int rounds = Integer.parseInt(a[2]);
    List<Case> cases = new ArrayList<>();
    for (String c : a[3].split(",")) {
      String[] p = c.split("x");
      cases.add(new Case(Long.parseLong(p[0]), Integer.parseInt(p[1])));
    }
    List<String> arms = new ArrayList<>(List.of(a[4].split(",")));
    String label = a[5];

    Files.createDirectories(work);
    Map<Long, Integer> maxCount = new TreeMap<>();
    for (Case c : cases) {
      maxCount.merge(c.size, c.count, Math::max);
    }
    for (var e : maxCount.entrySet()) {
      long t0 = System.nanoTime();
      makeSources(srcDir(work, e.getKey()), e.getKey(), e.getValue());
      System.out.printf(
          "sources %d x %d bytes in %.1f s%n",
          e.getValue(), e.getKey(), (System.nanoTime() - t0) / 1e9);
    }

    if (arms.contains("symlink") && !symlinksWork(work)) {
      System.out.println("symlink arm skipped: Files.createSymbolicLink fails for this process");
      arms.remove("symlink");
    }

    boolean header = !Files.exists(out);
    try (PrintWriter w = new PrintWriter(Files.newBufferedWriter(out,
        java.nio.file.StandardOpenOption.CREATE, java.nio.file.StandardOpenOption.APPEND))) {
      if (header) {
        w.println("label\tround\tsize\tcount\tarm\tposition\tcreate_ns\tdelete_ns");
      }
      for (int r = 0; r < rounds; r++) {
        for (int ci = 0; ci < cases.size(); ci++) {
          Case c = cases.get(ci);
          long free = Files.getFileStore(work).getUsableSpace();
          if (arms.contains("copy") && free < c.size * c.count + (1L << 30)) {
            System.out.printf("round %d %dB x %d skipped: %d bytes free%n", r, c.size, c.count, free);
            continue;
          }
          List<String> order = rotated(arms, r + ci);
          for (int pos = 0; pos < order.size(); pos++) {
            String arm = order.get(pos);
            long[] t = runArm(work, arm, c);
            w.printf("%s\t%d\t%d\t%d\t%s\t%d\t%d\t%d%n", label, r, c.size, c.count, arm, pos, t[0], t[1]);
            w.flush();
            System.out.printf("round %d %dB x %d %-7s create %8.1f us/file  delete %8.1f us/file%n",
                r, c.size, c.count, arm, t[0] / 1e3 / c.count, t[1] / 1e3 / c.count);
            // Lets lazy work from the previous arm (antivirus scans, the lazy writer) settle.
            Thread.sleep(1000);
          }
        }
      }
    }
  }

  static List<String> rotated(List<String> arms, int k) {
    List<String> r = new ArrayList<>();
    for (int i = 0; i < arms.size(); i++) {
      r.add(arms.get((i + k) % arms.size()));
    }
    return r;
  }

  static Path srcDir(Path work, long size) {
    return work.resolve("src-" + size);
  }

  static Path srcFile(Path work, long size, int i) {
    return srcDir(work, size).resolve("f" + i + ".bin");
  }

  static void makeSources(Path dir, long size, int count) throws IOException {
    Files.createDirectories(dir);
    byte[] chunk = new byte[(int) Math.min(size, 1 << 20)];
    new Random(size).nextBytes(chunk);
    for (int i = 0; i < count; i++) {
      Path f = dir.resolve("f" + i + ".bin");
      if (Files.exists(f) && Files.size(f) == size) {
        continue;
      }
      // Distinct leading bytes so that no two sources have the same contents.
      ByteBuffer.wrap(chunk).putInt(0, i);
      try (OutputStream os = Files.newOutputStream(f)) {
        long left = size;
        while (left > 0) {
          int n = (int) Math.min(left, chunk.length);
          os.write(chunk, 0, n);
          left -= n;
        }
      }
    }
  }

  static boolean symlinksWork(Path work) {
    Path t = work.resolve("symlink-probe");
    try {
      Files.deleteIfExists(t);
      Files.createSymbolicLink(t, work.toAbsolutePath());
      Files.delete(t);
      return true;
    } catch (IOException | UnsupportedOperationException e) {
      System.out.println("symlink probe: " + e);
      return false;
    }
  }

  static long[] runArm(Path work, String arm, Case c) throws IOException {
    Path dst = work.resolve("dst");
    if (Files.exists(dst)) {
      deleteTree(dst);
    }
    Files.createDirectory(dst);
    Path[] src = new Path[c.count];
    Path[] tgt = new Path[c.count];
    for (int i = 0; i < c.count; i++) {
      src[i] = srcFile(work, c.size, i).toAbsolutePath();
      tgt[i] = dst.resolve("f" + i + ".bin");
    }
    long t0 = System.nanoTime();
    switch (arm) {
      case "link" -> {
        for (int i = 0; i < c.count; i++) {
          Files.createLink(tgt[i], src[i]);
        }
      }
      case "copy" -> {
        for (int i = 0; i < c.count; i++) {
          Files.copy(src[i], tgt[i], REPLACE_EXISTING, COPY_ATTRIBUTES);
        }
      }
      case "symlink" -> {
        for (int i = 0; i < c.count; i++) {
          Files.createSymbolicLink(tgt[i], src[i]);
        }
      }
      default -> throw new IllegalArgumentException(arm);
    }
    long t1 = System.nanoTime();
    for (int i = 0; i < c.count; i++) {
      Files.delete(tgt[i]);
    }
    long t2 = System.nanoTime();
    Files.delete(dst);
    return new long[] {t1 - t0, t2 - t1};
  }

  static void deleteTree(Path p) throws IOException {
    try (Stream<Path> s = Files.walk(p)) {
      for (Path q : s.sorted(Comparator.reverseOrder()).toList()) {
        Files.delete(q);
      }
    }
  }
}
