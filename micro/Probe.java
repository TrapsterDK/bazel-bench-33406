// Checks the limitations of hard links on Windows through the JDK calls Bazel uses.
//
// Usage: java Probe.java <workDir> [name=<dir> ...]
//   Each name=<dir> is a scratch directory on another volume or file system, for example
//   ntfs2=V:\p refs=R:\p devdrive=X:\p exfat=E:\p fat32=F:\p smb=\\localhost\bench\p
//
// Prints one line per check: <check>\t<result>\t<detail>.
import static java.nio.file.StandardCopyOption.COPY_ATTRIBUTES;
import static java.nio.file.StandardCopyOption.REPLACE_EXISTING;

import com.sun.nio.file.ExtendedOpenOption;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.channels.SeekableByteChannel;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.nio.file.StandardOpenOption;
import java.nio.file.attribute.AclEntry;
import java.nio.file.attribute.AclEntryPermission;
import java.nio.file.attribute.AclEntryType;
import java.nio.file.attribute.AclFileAttributeView;
import java.nio.file.attribute.UserPrincipal;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Stream;

public class Probe {
  interface Check {
    String run() throws Exception;
  }

  static void check(String name, Check c) {
    String result;
    try {
      result = "ok\t" + c.run();
    } catch (Throwable t) {
      result = "error\t" + t.getClass().getName() + ": " + t.getMessage();
    }
    System.out.println(name + "\t" + result.replace('\n', ' ').replace('\r', ' '));
  }

  static String describe(Throwable t) {
    return t.getClass().getName() + ": " + t.getMessage();
  }

  public static void main(String[] a) throws Exception {
    Path work = Paths.get(a[0]).toAbsolutePath();
    Map<String, Path> roots = new LinkedHashMap<>();
    for (int i = 1; i < a.length; i++) {
      String[] kv = a[i].split("=", 2);
      roots.put(kv[0], Paths.get(kv[1]));
    }
    fresh(work);
    for (Path r : roots.values()) {
      try {
        fresh(r);
      } catch (IOException e) {
        System.out.println("setup\terror\t" + r + ": " + describe(e));
      }
    }

    // Which file systems support Files.createLink at all.
    check("link-same-dir:work", () -> linkSameDir(work));
    for (var e : roots.entrySet()) {
      check("link-same-dir:" + e.getKey(), () -> linkSameDir(e.getValue()));
    }

    // Across volumes, and Bazel's fallback (Files.copy with COPY_ATTRIBUTES) after the failure.
    for (var e : roots.entrySet()) {
      check("link-cross:work->" + e.getKey(), () -> linkAcross(work, e.getValue()));
      check("link-cross:" + e.getKey() + "->work", () -> linkAcross(e.getValue(), work));
    }

    // Link count limit, and whether the failure is an IOException that Bazel's fallback catches.
    check("max-links:work", () -> maxLinks(work.resolve("many"), 5000));
    for (String k : List.of("refs", "devdrive", "smb")) {
      if (roots.containsKey(k)) {
        int limit = k.equals("smb") ? 5000 : 70000;
        check("max-links:" + k, () -> maxLinks(roots.get(k).resolve("many"), limit));
      }
    }

    check("dir-hardlink", () -> {
      Path d = Files.createDirectory(work.resolve("adir"));
      Files.createLink(work.resolve("adir-link"), d);
      return "created a directory hard link";
    });

    // Attributes and ACL belong to the file, not to the link.
    check("readonly-set-through-link", () -> {
      Path[] p = pair(work, "ro");
      Files.setAttribute(p[1], "dos:readonly", true);
      return "source readonly=" + Files.getAttribute(p[0], "dos:readonly");
    });
    check("readonly-after-bazel-style-delete", () -> {
      // Bazel's WindowsFileSystem.delete (native DeletePath in src/main/native/windows/file.cc)
      // clears FILE_ATTRIBUTE_READONLY on the path before DeleteFileW. Emulate it on a link to a
      // read-only file, the way the hardlink sandbox's tree deleter would.
      Path[] p = pair(work, "ro2");
      Files.setAttribute(p[0], "dos:readonly", true);
      boolean before = (boolean) Files.getAttribute(p[0], "dos:readonly");
      if ((boolean) Files.getAttribute(p[1], "dos:readonly")) {
        Files.setAttribute(p[1], "dos:readonly", false);
      }
      Files.delete(p[1]);
      return "source readonly before=" + before
          + " after deleting the link=" + Files.getAttribute(p[0], "dos:readonly");
    });
    check("acl-set-through-link", () -> {
      Path[] p = pair(work, "acl");
      UserPrincipal guests =
          work.getFileSystem().getUserPrincipalLookupService().lookupPrincipalByName("Guests");
      AclFileAttributeView v = Files.getFileAttributeView(p[1], AclFileAttributeView.class);
      List<AclEntry> acl = new ArrayList<>(v.getAcl());
      acl.add(0, AclEntry.newBuilder().setType(AclEntryType.DENY).setPrincipal(guests)
          .setPermissions(Set.of(AclEntryPermission.WRITE_DATA)).build());
      v.setAcl(acl);
      boolean seen = Files.getFileAttributeView(p[0], AclFileAttributeView.class).getAcl().stream()
          .anyMatch(e -> e.principal().equals(guests) && e.type() == AclEntryType.DENY);
      return "deny ACE added through the link visible on the source=" + seen;
    });

    // Writing through a link writes the one file.
    check("write-through-link", () -> {
      Path[] p = pair(work, "wr");
      Files.writeString(p[1], "changed", StandardOpenOption.WRITE, StandardOpenOption.TRUNCATE_EXISTING);
      return "source now reads \"" + Files.readString(p[0]) + "\"";
    });
    check("write-through-link-to-readonly-file", () -> {
      Path[] p = pair(work, "wr2");
      Files.setAttribute(p[0], "dos:readonly", true);
      try {
        Files.writeString(p[1], "changed", StandardOpenOption.WRITE);
        return "write succeeded, source reads \"" + Files.readString(p[0]) + "\"";
      } catch (IOException e) {
        return "write refused: " + describe(e);
      } finally {
        Files.setAttribute(p[0], "dos:readonly", false);
      }
    });

    // Sharing modes are per file: a handle opened through any name without FILE_SHARE_DELETE
    // blocks deleting every other name.
    check("delete-link-while-source-open:nio-NOSHARE_DELETE", () -> {
      Path[] p = pair(work, "o1");
      try (SeekableByteChannel ch =
          Files.newByteChannel(p[0], StandardOpenOption.READ, ExtendedOpenOption.NOSHARE_DELETE)) {
        return tryDelete(p[1]);
      }
    });
    check("control:delete-source-name-while-open-NOSHARE_DELETE", () -> {
      Path[] p = pair(work, "o0");
      try (SeekableByteChannel ch =
          Files.newByteChannel(p[0], StandardOpenOption.READ, ExtendedOpenOption.NOSHARE_DELETE)) {
        return tryDelete(p[0]);
      }
    });
    check("delete-link-while-source-open:java.io.FileInputStream", () -> {
      Path[] p = pair(work, "o2");
      try (FileInputStream in = new FileInputStream(p[0].toFile())) {
        return tryDelete(p[1]);
      }
    });
    check("delete-link-while-source-open:nio-default(share-delete)", () -> {
      Path[] p = pair(work, "o3");
      try (SeekableByteChannel ch = Files.newByteChannel(p[0], StandardOpenOption.READ)) {
        String r = tryDelete(p[1]);
        return r + "; link name visible afterwards=" + Files.exists(p[1]);
      }
    });
    check("delete-open-link-then-reuse-name(posix-semantics)", () -> {
      Path[] p = pair(work, "o4");
      try (SeekableByteChannel ch = Files.newByteChannel(p[1], StandardOpenOption.READ)) {
        Files.delete(p[1]);
        boolean visible = Files.exists(p[1]);
        Files.writeString(p[1], "new");
        return "name visible after delete=" + visible + "; new file at the same name created";
      }
    });
    check("create-link-while-source-open-for-write", () -> {
      Path s = Files.writeString(work.resolve("o5"), "x");
      try (FileOutputStream out = new FileOutputStream(s.toFile(), true)) {
        Files.createLink(work.resolve("o5.link"), s);
        return "link created";
      }
    });
    check("create-link-while-source-open-NOSHARE_WRITE_DELETE", () -> {
      Path s = Files.writeString(work.resolve("o6"), "x");
      try (SeekableByteChannel ch = Files.newByteChannel(s, StandardOpenOption.READ,
          ExtendedOpenOption.NOSHARE_WRITE, ExtendedOpenOption.NOSHARE_DELETE)) {
        Files.createLink(work.resolve("o6.link"), s);
        return "link created";
      }
    });
    check("rename-dir-with-open-file-inside", () -> {
      // AsynchronousTreeDeleter first moves the sandbox directory into a trash directory.
      Path d = Files.createDirectory(work.resolve("sb"));
      Path[] p = pair(work, "o7");
      Files.createLink(d.resolve("in"), p[0]);
      try (FileInputStream in = new FileInputStream(d.resolve("in").toFile())) {
        try {
          Files.move(d, work.resolve("sb-trash"));
          return "renamed";
        } catch (IOException e) {
          return "rename refused: " + describe(e);
        }
      }
    });
  }

  static void fresh(Path dir) throws IOException {
    if (Files.exists(dir)) {
      try (Stream<Path> s = Files.walk(dir)) {
        for (Path q : s.sorted(Comparator.reverseOrder()).toList()) {
          try {
            Files.setAttribute(q, "dos:readonly", false);
          } catch (IOException | UnsupportedOperationException ignored) {
            // FAT and SMB paths may not expose DOS attributes the same way.
          }
          Files.delete(q);
        }
      }
    }
    Files.createDirectories(dir);
  }

  static Path[] pair(Path dir, String name) throws IOException {
    Path s = Files.writeString(dir.resolve(name), "original", StandardCharsets.UTF_8);
    Path l = dir.resolve(name + ".link");
    Files.createLink(l, s);
    return new Path[] {s, l};
  }

  static String tryDelete(Path p) {
    try {
      Files.delete(p);
      return "deleted";
    } catch (IOException e) {
      return "delete refused: " + describe(e);
    }
  }

  static String linkSameDir(Path dir) throws IOException {
    Path s = Files.writeString(dir.resolve("same-src"), "x");
    Files.createLink(dir.resolve("same-link"), s);
    return "link created; source link count=" + linkCount(s);
  }

  static Object linkCount(Path p) {
    try {
      return Files.getAttribute(p, "unix:nlink");
    } catch (Exception e) {
      return "n/a";
    }
  }

  static String linkAcross(Path srcDir, Path linkDir) throws IOException {
    Path s = Files.writeString(srcDir.resolve("cross-src-" + System.nanoTime()), "x");
    Path l = linkDir.resolve("cross-link-" + System.nanoTime());
    try {
      Files.createLink(l, s);
      return "link created";
    } catch (IOException e) {
      // HardlinkedSandboxedSpawn.hardLinkOrCopy catches IOException and copies.
      Files.copy(s, l, REPLACE_EXISTING, COPY_ATTRIBUTES);
      return "link failed (" + describe(e) + "); Bazel-style copy fallback succeeded";
    }
  }

  static String maxLinks(Path dir, int limit) throws IOException {
    Files.createDirectories(dir);
    Path s = Files.writeString(dir.resolve("src"), "x");
    int n = 0;
    String failure = "none up to " + limit + " links";
    long t0 = System.nanoTime();
    for (; n < limit; n++) {
      try {
        Files.createLink(dir.resolve("l" + n), s);
      } catch (Exception e) {
        failure = describe(e) + " (IOException=" + (e instanceof IOException) + ")";
        break;
      }
    }
    long t1 = System.nanoTime();
    String fallback;
    try {
      Files.copy(s, dir.resolve("fallback"), REPLACE_EXISTING, COPY_ATTRIBUTES);
      fallback = "copy fallback succeeded";
    } catch (IOException e) {
      fallback = "copy fallback failed: " + describe(e);
    }
    for (int i = 0; i < n; i++) {
      Files.delete(dir.resolve("l" + i));
    }
    return String.format("created %d extra links (%.1f us/link); next link: %s; %s",
        n, (t1 - t0) / 1e3 / Math.max(n, 1), failure, fallback);
  }
}
