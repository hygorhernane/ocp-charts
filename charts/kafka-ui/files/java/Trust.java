// Java's own list of authorities, and yours: writes them into one file. Usage: java Trust.java <file> <folder>
import java.io.*;
import java.nio.file.*;
import java.security.KeyStore;
import java.security.cert.*;

public class Trust {
  public static void main(String[] a) throws Exception {
    var password = "changeit".toCharArray();
    var store = KeyStore.getInstance("PKCS12");
    store.load(null, null);
    var own = KeyStore.getInstance(new File(System.getProperty("java.home"), "lib/security/cacerts"), password);
    for (var e = own.aliases(); e.hasMoreElements(); ) { var n = e.nextElement(); if (own.getCertificate(n) != null) store.setCertificateEntry(n, own.getCertificate(n)); }
    int added = 0;
    try (var files = Files.list(Path.of(a[1]))) {
      for (var f : files.filter(x -> x.toString().endsWith(".crt") || x.toString().endsWith(".pem")).sorted().toList()) {
        try (var in = new BufferedInputStream(Files.newInputStream(f))) {
          for (var c : CertificateFactory.getInstance("X.509").generateCertificates(in)) store.setCertificateEntry("own-" + added++, c);
        } catch (CertificateException e) { System.out.println("chart: FAILED: " + f.getFileName() + " holds no readable certificate: " + e.getMessage()); System.exit(1); }
      }
    }
    try (var out = new FileOutputStream(a[0])) { store.store(out, password); }
    System.out.println("chart: " + added + " certificate(s) of yours added to Java's own");
  }
}
