import com.google.devtools.build.lib.util.regex.RegexUtil;
import java.lang.management.ManagementFactory;
import java.util.*;
import java.util.function.*;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import java.util.stream.*;

/** Prints the CPU time per string for one kind of pattern. Strings only match if the name says so. */
public class RegexBench {
  record Kind(String name, String regex, IntFunction<String> string) {}

  /** 40% of the paths are below testlogs. */
  static String path(int i) {
    String dir = "/services/area" + i % 10 + "/component" + i % 200 + "/src/main/library/";
    return i % 5 < 2
        ? "bazel-out/k8-fastbuild/testlogs" + dir + "shard_" + i + "_of_100000/attempt_1.log"
        : "bazel-out/k8-fastbuild/bin" + dir + "_objs/module_" + i + ".pic.o";
  }

  static String each(int count, String format) {
    return IntStream.range(0, count).mapToObj(format::formatted).collect(Collectors.joining("|"));
  }

  static final List<Kind> KINDS = List.of(
      new Kind("issue-32287", ".*(((synced_folder_failure|model_configuration_markers|personal_api_keys)_browser_test|run_admin_panel_e2e)/test.outputs(/.*)?|build/vulnerability/repository_report[.](grype[.]json|summary(/.*)?))", RegexBench::path),
      new Kind("testlogs", ".*/testlogs/.*/(coverage\\.dat|test\\.[^/]*(/.*)?|test_attempts/.*)", RegexBench::path),
      new Kind("suffixes", ".*-real-[^/]*(\\.pb|-request\\.json|-skips\\.txt)", RegexBench::path),
      new Kind("teams-x20", "(?:" + each(20, "services/team%d/.*") + ")", RegexBench::path),
      new Kind("bin-teams-x20", "bazel-out/[^/]*/bin/(?:" + each(20, "services/team%d/.*") + ")", RegexBench::path),
      new Kind("mnemonics-x100", "(" + each(100, "Mnemonic%d") + ")", i -> "Javac" + i % 50),
      new Kind("mnemonics-x100-on-paths", "(" + each(100, "Mnemonic%d") + ")", RegexBench::path),
      new Kind("wildcard-in-group", "(.*/team[0-9]+/.*|.*\\.dat)", RegexBench::path),
      new Kind("mixed-x500", "(.*\\.dat|" + each(500, "services/team%d/.*") + ")", RegexBench::path),
      new Kind("mixed-x100-all-match", "(.*\\.dat|" + each(100, "services/team%d/.*") + "|.*\\.(o|log))", RegexBench::path),
      new Kind("wildcard-bin-x500", ".*/fastbuild/bin/(?:" + each(500, "services/team%d/.*") + ")", i -> path(i).replace("k8-", "k8/")),
      new Kind("wildcard-teams-x100", ".*/(?:" + each(100, "team%d") + ")/.*", RegexBench::path),
      new Kind("wildcard-names-x100", ".*(?:" + each(100, "Mnemonic%d") + ")", RegexBench::path),
      new Kind("wildcard-short-bin-x500", ".*/bin/(?:" + each(500, "services/team%d/.*") + ")", RegexBench::path),
      new Kind("file-names-x3", ".*/(coverage\\.dat|test\\.xml|report\\.json)", RegexBench::path),
      new Kind("issue-32287-test-outputs", ".*(((synced_folder_failure|model_configuration_markers|personal_api_keys)_browser_test|run_admin_panel_e2e)/test.outputs(/.*)?|build/vulnerability/repository_report[.](grype[.]json|summary(/.*)?))", i -> path(i).replaceAll("shard_.*", "test_" + i + "/test.outputs/outputs.zip")),
      new Kind("extensions-x4", ".*\\.(pb|xml|dat|json)", RegexBench::path),
      new Kind("bin-dirs-x10", ".*/bin/(?:" + each(10, "pkg%d/gen") + ")/.*", RegexBench::path),
      new Kind("names-x26", ".*/(?:" + IntStream.range(0, 26).mapToObj(i -> (char) ('a' + i) + "_name").collect(Collectors.joining("|")) + ")/.*", RegexBench::path),
      new Kind("extensions-x50", ".*[.](" + each(50, "ext%d") + ")", RegexBench::path),
      new Kind("mixed-x10", "(.*\\.dat|" + each(10, "services/team%d/.*") + ")", RegexBench::path),
      new Kind("names-x26-all-match", ".*/(?:" + each(26, "name_%d") + ")/.*", i -> path(i) + "/name_" + i % 26 + "/x"),
      new Kind("mixed-x30", "(.*\\.dat|" + each(30, "services/team%d/.*") + ")", RegexBench::path),
      new Kind("mixed-x60", "(.*\\.dat|" + each(60, "services/team%d/.*") + ")", RegexBench::path),
      new Kind("bin-dirs-x30", ".*/bin/(?:" + each(30, "pkg%d/gen") + ")/.*", RegexBench::path),
      new Kind("bin-dirs-x60", ".*/bin/(?:" + each(60, "pkg%d/gen") + ")/.*", RegexBench::path));

  /** Patterns with a given number of literals, for which the regex engine is fast. */
  static Kind sweep(String name, int count) {
    String regex = switch (name) {
      case "mixed" -> "(.*\\.data|" + each(count - 1, "services/team%d/.*") + ")";
      case "bin-dirs" -> ".*/bin/(?:" + each(count, "package%d/gen") + ")/.*";
      case "extensions" -> ".*\\.(" + each(count, "ext%d") + ")";
      default -> throw new IllegalArgumentException(name);
    };
    return new Kind(name + "-n" + count, regex, RegexBench::path);
  }

  static final List<String> EXTENSIONS = List.of(
      "pb", "xml", "dat", "json", "html", "css", "jar", "zip", "whl", "pdf", "png", "svg", "gif", "jpg",
      "yaml", "toml", "csv", "sql", "wasm", "dll", "exe", "pdb", "dylib", "rlib", "proto", "textproto",
      "lcov", "sarif", "webp", "woff", "mp4", "gz");
  static final List<String> ISSUE_NAMES = List.of(
      "synced_folder_failure_browser_test/test.outputs/outputs.zip",
      "model_configuration_markers_browser_test/test.outputs/outputs.zip",
      "personal_api_keys_browser_test/test.outputs/outputs.zip",
      "run_admin_panel_e2e/test.outputs/outputs.zip",
      "build/vulnerability/repository_report.grype.json");

  /**
   * Patterns with literals of which none is part of another one. No string matches (none), or every
   * string does, with the alternatives spread evenly (even) or always with the last one (last).
   */
  static Kind matching(String name, int count, String strings) {
    List<String> names = switch (name) {
      // a_name to z_name, then A_name to F_name.
      case "names" -> IntStream.range(0, count)
          .mapToObj(i -> (char) (i < 26 ? 'a' + i : 'A' + i - 26) + "_name").toList();
      case "extensions" -> EXTENSIONS.subList(0, count);
      case "issue" -> ISSUE_NAMES;
      case "testlogs" -> List.of("testlogs/pkg/test.xml");
      default -> throw new IllegalArgumentException(name);
    };
    String alternatives = String.join("|", names);
    String regex = switch (name) {
      case "names" -> ".*/(?:" + alternatives + ")/.*";
      case "extensions" -> ".*\\.(" + alternatives + ")";
      case "issue" -> KINDS.get(0).regex;
      default -> KINDS.get(1).regex;
    };
    String separator = name.equals("extensions") ? "." : "/";
    String end = name.equals("names") ? "/x" : "";
    return new Kind(name + "-n" + names.size() + "-" + strings + (strings.equals("none") ? "" : "-all-match"), regex,
        strings.equals("none") ? RegexBench::path
            : i -> path(i) + separator + names.get(strings.equals("last") ? names.size() - 1 : i % names.size()) + end);
  }

  /**
   * Regexes with other syntax, as a Bazel server has used before. Without them, a side whose
   * RegexUtil itself uses fewer kinds of nodes gets faster code from the JIT for java.util.regex.
   */
  static final String[] OTHERS = {
    "\\G(?:\\((?:\\?:|(?!\\?))|\\[\\^?+[^\\[\\]\\\\&]++]|\\{[^}]*+}|\\\\\\p{Punct}|[^\\\\\\[(])",
    "(?:\\^|\\((?:\\?:)?)*+\\.[*+]", "(?:[^\\[(\\\\]|\\\\\\.)*+", "(a|b)+?c{2,3}", ".*x\\z", "^a?b*+$",
  };

  public static void main(String[] args) {
    for (String regex : OTHERS) {
      Matcher matcher = Pattern.compile(regex, Pattern.DOTALL).matcher(regex);
      for (int i = 0; i < 20_000; i++) {
        matcher.reset().find();
      }
    }
    Kind kind = args.length == 3 ? matching(args[0], Integer.parseInt(args[1]), args[2]) : args.length == 1 ? KINDS.get(Integer.parseInt(args[0])) : sweep(args[0], Integer.parseInt(args[1]));
    String[] strings = IntStream.range(0, 100_000).mapToObj(kind.string).toArray(String[]::new);
    Collections.shuffle(Arrays.asList(strings), new Random(1));
    Predicate<String> matcher =
        RegexUtil.asOptimizedMatchingPredicate(Pattern.compile(kind.regex, Pattern.DOTALL));
    var threads = ManagementFactory.getThreadMXBean();
    double[] ns = new double[9];
    for (int i = -6; i < ns.length; i++) {
      long start = threads.getCurrentThreadCpuTime();
      int matches = 0;
      for (String s : strings) {
        if (matcher.test(s)) {
          matches++;
        }
      }
      if (matches != (kind.name.endsWith("all-match") ? strings.length : 0)) {
        throw new AssertionError(matches);
      }
      if (i >= 0) {
        ns[i] = (threads.getCurrentThreadCpuTime() - start) / (double) strings.length;
      }
    }
    Arrays.sort(ns);
    System.out.printf("%s %.1f%n", kind.name, ns[4]);
  }
}
