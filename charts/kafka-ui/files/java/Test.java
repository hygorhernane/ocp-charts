// helm test: is everything closed without sign-in, is a wrong password refused, are the Kafka clusters in reach?
import java.net.*;
import java.net.http.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.regex.*;

public class Test {
  static boolean bad;
  static final String PAGE = System.getenv("PAGE"), NUMBERS = System.getenv("NUMBERS");
  static HttpClient client() { return HttpClient.newBuilder().cookieHandler(new CookieManager()).version(HttpClient.Version.HTTP_1_1).build(); }
  static void say(boolean ok, String text) { System.out.println((ok ? "ok " : "FAILED ") + text); bad |= !ok; }

  static HttpResponse<String> get(HttpClient c, String url) throws Exception {
    return c.send(HttpRequest.newBuilder(URI.create(url)).timeout(java.time.Duration.ofSeconds(20)).build(), HttpResponse.BodyHandlers.ofString());
  }

  static HttpClient signIn(String user, String password) throws Exception {
    var c = client();
    var form = "username=" + URLEncoder.encode(user, StandardCharsets.UTF_8) + "&password=" + URLEncoder.encode(password, StandardCharsets.UTF_8);
    c.send(HttpRequest.newBuilder(URI.create(PAGE + "/login")).header("Content-Type", "application/x-www-form-urlencoded").POST(HttpRequest.BodyPublishers.ofString(form)).build(), HttpResponse.BodyHandlers.ofString());
    return c;
  }

  public static void main(String[] a) throws Exception {
    try {
      say(get(client(), NUMBERS + "/actuator/health").body().contains("\"UP\""), "Kafbat UI is healthy");
      int code = get(client(), PAGE + "/api/clusters").statusCode();
      say(code == 302 || code == 401, "closed without sign-in (" + code + ")");
      code = get(client(), PAGE + "/actuator/prometheus").statusCode();
      say(code != 200, "its numbers are not on the public port (" + code + ")");
      var names = System.getenv("CLUSTERS").split("\n");
      if ("local".equals(System.getenv("SIGNIN"))) {
        code = get(signIn(System.getenv("USER_NAME"), "wrong"), PAGE + "/api/clusters").statusCode();
        say(code != 200, "a wrong password is refused");
        var c = signIn(System.getenv("USER_NAME"), Files.readString(Path.of("/secrets/password")).strip());
        for (var n : names) {
          String state = "unknown", body = "", why = "";
          for (int i = 0; i < 30 && !state.equals("ONLINE"); i++) {
            if (i > 0) Thread.sleep(3000);
            body = get(c, PAGE + "/api/clusters").body();
            var m = Pattern.compile("\\{\"name\":\"" + Pattern.quote(n) + "\",[^{]*?\"status\":\"([A-Z]+)\"").matcher(body);
            if (!m.find()) { state = "not in the list"; continue; }
            state = m.group(1);
            var x = Pattern.compile("\\G[^{]*?\"lastError\":\\{[^}]*?\"message\":\"([^\"]{0,300})").matcher(body);
            why = x.find(m.end()) ? ", " + x.group(1) : "";
          }
          say(state.equals("ONLINE"), "Kafka cluster " + n + ": " + state + (state.equals("ONLINE") ? "" : why + ". The log of Kafbat UI says why"));
        }
      } else {
        var r = get(client(), PAGE + "/api/config/authentication");
        say(r.statusCode() == 200 && r.body().contains(System.getenv("SIGNIN").equals("oidc") ? "OAUTH2" : "LDAP"), "the page offers the sign-in: " + r.body());
        for (int i = 0; i < names.length; i++)
          for (var s : System.getenv("SERVERS").split("\n")[i].split(","))
            try (var k = new Socket()) { int p = s.lastIndexOf(':'); k.connect(new InetSocketAddress(s.substring(0, p).strip(), Integer.parseInt(s.substring(p + 1).strip())), 8000); say(true, "Kafka cluster " + names[i] + ": " + s + " answers"); }
            catch (Exception e) { say(false, "Kafka cluster " + names[i] + ": " + s + ": " + e); }
      }
    } catch (Exception e) { say(false, e.toString()); }
    System.exit(bad ? 1 : 0);
  }
}
