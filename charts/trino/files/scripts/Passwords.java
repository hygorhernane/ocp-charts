// Writes Trino's password file. Arguments: folder with one file for each account, holding its password; the file to write.
import java.nio.file.*;
import java.security.SecureRandom;
import java.util.*;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;

class Passwords {
    public static void main(String[] a) throws Exception {
        List<String> lines = new ArrayList<>();
        SecureRandom random = new SecureRandom();
        HexFormat hex = HexFormat.of();
        try (DirectoryStream<Path> files = Files.newDirectoryStream(Path.of(a[0]))) {
            for (Path f : files) {
                String name = f.getFileName().toString();
                if (name.startsWith(".")) continue;
                String password = Files.readString(f).strip();
                if (password.length() < 12) throw new IllegalArgumentException("the password of " + name + " has fewer than 12 characters");
                byte[] salt = new byte[16];
                random.nextBytes(salt);
                byte[] hash = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA1").generateSecret(new PBEKeySpec(password.toCharArray(), salt, 100_000, 256)).getEncoded();
                lines.add(name + ":100000:" + hex.formatHex(salt) + ":" + hex.formatHex(hash));
            }
        }
        Files.write(Path.of(a[1]), lines);
    }
}
