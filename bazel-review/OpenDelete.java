import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.file.Files;
import java.nio.file.Path;

public class OpenDelete {
  static void check(String label, Path file, InputStream in) throws IOException {
    try (in) {
      in.read();
      Files.delete(file);
      System.out.println("RESULT delete while open through " + label + ": deleted");
    } catch (IOException e) {
      System.out.println("RESULT delete while open through " + label + ": " + e);
    }
  }

  public static void main(String[] args) throws IOException {
    Path a = Files.writeString(Path.of("open-a.txt"), "42");
    Path b = Files.writeString(Path.of("open-b.txt"), "42");
    check("FileInputStream", a, new FileInputStream(a.toFile()));
    check("Files.newInputStream", b, Files.newInputStream(b));
  }
}
