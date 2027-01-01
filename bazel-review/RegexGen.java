import com.google.devtools.build.lib.util.StringEncoding;
import com.google.devtools.build.lib.util.regex.RegexUtil;
import java.util.*;
import java.util.regex.*;
public class RegexGen {
  static final String[] ATOMS = {"a","b","c","ab","abc","/","-","\\.","\\-","\\|","\\(","\\\\",".",".*",".*",".+","^","$","[ab]","[^a]","[^/]*","[|]","[(]","[^]a]","[a&&b]","[a-c]","[[a]b]","\\d","\\w*","\\Qa|b\\E","\\Q(","\\x61","\\1","{","}","]","\u00e4","\ud83d\ude00","\n"," ","#","(?i)","(?x)","(?s)","\\b","\\G","\\z","\\A"};
  static final String[] QUANT = {"?","*","+","??","*?","+?","?+","*+","++","{0}","{2}","{0,1}","{1,2}","{0,}"};
  static final String[] OPEN = {"(","(","(","(?:","(?:","(?=","(?!","(?<=","(?<!","(?>","(?<n>","(?i:","(?x:"};
  static final String[] HAY = {"a","b","c","ab","abc","/","-",".","|","(",")","\\","a|b","\u00e4","\ud83d\ude00","\n"," ","#","A","B","1","{","}","2",",","]","0","?"};
  static String gen(Random r, int d) {
    var sb = new StringBuilder(); int alts = 1 + r.nextInt(3);
    for (int i = 0; i < alts; i++) {
      if (i > 0) sb.append('|');
      for (int n = r.nextInt(4); n >= 0; n--) {
        if (d > 0 && r.nextInt(3) == 0) sb.append(OPEN[r.nextInt(r.nextInt(3) == 0 ? OPEN.length : 5)]).append(gen(r, d - 1)).append(')');
        else sb.append(ATOMS[r.nextInt(r.nextInt(3) == 0 ? ATOMS.length : 21)]);
        if (r.nextInt(4) == 0) sb.append(QUANT[r.nextInt(QUANT.length)]);
      }
    }
    return sb.toString();
  }
  // A string that likely matches: the pattern text with alternatives picked and syntax removed.
  static String near(Random r, String p) {
    var sb = new StringBuilder();
    for (int i = 0; i < p.length(); i++) {
      char c = p.charAt(i);
      if (c == '|' && r.nextInt(2) == 0) { if (r.nextBoolean()) sb.setLength(0); else break; }
      else if ("()?:*+^$[]\\{}".indexOf(c) >= 0) { if (r.nextInt(40) == 0) sb.append(c); }
      else if (r.nextInt(12) != 0) sb.append(c);
    }
    return sb.toString();
  }
  static final class Budget extends RuntimeException { Budget() { super(null, null, false, false); } }
  record Bounded(String s, int[] left) implements CharSequence {
    public char charAt(int i) { if (--left[0] < 0) throw new Budget(); return s.charAt(i); }
    public int length() { return s.length(); }
    public CharSequence subSequence(int a, int b) { return new Bounded(s.substring(a, b), left); }
    public String toString() { return s; }
  }
  public static void main(String[] a) throws Exception {
    var r = new Random(Long.parseLong(a[0])); long until = System.nanoTime() + Long.parseLong(a[1]) * 1_000_000_000L;
    var lit = RegexUtil.class.getDeclaredMethod("requiredLiterals", Pattern.class); lit.setAccessible(true);
    long pats = 0, checks = 0, hits = 0, filt = 0, saved = 0; int bad = 0; int maxFlag = 0;
    while (System.nanoTime() < until && bad < 10) {
      String p = gen(r, 3); if (r.nextInt(4) > 0) p = ".*(" + p + ")"; Pattern o;
      int flags = r.nextInt(10) == 0 ? new int[]{Pattern.CASE_INSENSITIVE, Pattern.COMMENTS, Pattern.LITERAL}[r.nextInt(3)] : 0;
      try { o = Pattern.compile(p, Pattern.DOTALL | flags); } catch (PatternSyntaxException e) { continue; }
      @SuppressWarnings("unchecked") var req = (Collection<String>) lit.invoke(null, o);
      var opt = flags == 0 ? RegexUtil.asOptimizedMatchingPredicate(o) : null; pats++; if (!req.contains("")) filt++;
      for (int i = 0; i < 24; i++) {
        var h = new StringBuilder(); if (i % 2 == 0) h.append(near(r, p)); else for (int n = r.nextInt(8); n > 0; n--) h.append(HAY[r.nextInt(HAY.length)]);
        String s = h.length() > 16 ? h.substring(0, 16) : h.toString();
        s = new String(s.getBytes("UTF-8"), "UTF-8");
        boolean m; try { m = o.matcher(new Bounded(s, new int[]{200_000})).matches(); } catch (Budget e) { continue; }
        String in = StringEncoding.unicodeToInternal(s); checks++; if (m) hits++;
        boolean any = req.stream().anyMatch(in::contains); if (!any) saved++;
        if (m && !any || opt != null && opt.test(in) != m) { bad++; System.out.println("BAD " + p + " <" + s + "> " + flags + " " + req); }
      }
    }
    System.out.printf("seed %s patterns %d with literals %d checks %d matches %d ruled out %d bad %d%n", a[0], pats, filt, checks, hits, saved, bad);
    if (bad > 0) System.exit(1);
  }
}
