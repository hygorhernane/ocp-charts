// The chart's small program. It runs with the Java and the libraries of Metabase itself, so that one image is enough.
//   authorities   one list of certificate authorities for Java and for PostgreSQL: the public ones and your own
//   drivers       downloads the extra database drivers of the values and checks them
//   setup         prepares a Metabase that only this pod can reach: administrator, databases
//   wait          waits until this setup is done
//   test          helm test
import com.fasterxml.jackson.databind.*;
import com.fasterxml.jackson.databind.node.*;
import java.io.*; import java.net.*; import java.net.http.*; import java.nio.file.*; import java.security.*; import java.security.cert.*; import java.sql.*; import java.time.Duration; import java.util.*;

public class Chart {
    static final ObjectMapper JSON = new ObjectMapper();
    static final HttpClient WEB = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(10)).build();
    static final Path CONFIG = Path.of("/config/chart.json");
    static String base, session; static boolean bad;

    static void say(String s) { System.out.println("chart: " + s); }
    static void fail(String s) { say("FAILED: " + s); System.exit(1); }
    static String env(String k) { return Objects.requireNonNullElse(System.getenv(k), ""); }
    static String secret(String file) throws IOException { return Files.readString(Path.of(file)).strip(); }
    static String cut(String s) { return s.length() > 400 ? s.substring(0, 400) : s; }
    static JsonNode chart() throws IOException { return JSON.readTree(CONFIG.toFile()); }

    record Answer(int code, String text) { JsonNode json() throws IOException { return JSON.readTree(text); } boolean ok() { return code / 100 == 2; } }
    static Answer call(String method, String path, JsonNode body) throws Exception {
        var r = HttpRequest.newBuilder(URI.create(base + path)).timeout(Duration.ofMinutes(2)).header("Content-Type", "application/json");
        if (session != null) r.header("X-Metabase-Session", session);
        if (env("SITE_URL").startsWith("https:")) r.header("X-Forwarded-Proto", "https");
        var a = WEB.send(r.method(method, body == null ? HttpRequest.BodyPublishers.noBody() : HttpRequest.BodyPublishers.ofString(JSON.writeValueAsString(body))).build(), HttpResponse.BodyHandlers.ofString());
        return new Answer(a.statusCode(), a.body());
    }
    static ObjectNode object(Object... kv) { var o = JSON.createObjectNode(); for (int i = 0; i < kv.length; i += 2) o.set((String) kv[i], JSON.valueToTree(kv[i + 1])); return o; }

    static Connection database() throws SQLException {
        var p = new Properties(); p.put("user", env("MB_DB_USER")); p.put("password", env("MB_DB_PASS")); p.put("connectTimeout", "5"); p.put("socketTimeout", "20");
        return new org.postgresql.Driver().connect(env("MB_DB_CONNECTION_URI"), p);
    }
    static Connection waitForDatabase() throws Exception {
        for (int i = 0; ; i++) {
            try { return database(); } catch (SQLException e) { if (i % 10 == 0) say("waiting for the database: " + e.getMessage()); if (i > 150) fail("no database after five minutes"); }
            Thread.sleep(2000);
        }
    }

    static void authorities() throws Exception {
        String system = "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem";
        var all = new StringBuilder(Files.readString(Path.of(system))); int own = 0;
        var store = KeyStore.getInstance("PKCS12"); store.load(null, null); var x509 = CertificateFactory.getInstance("X.509");
        try (var files = Files.newDirectoryStream(Path.of("/ca-sources"), "*.{crt,pem}")) { for (Path f : files) all.append('\n').append(Files.readString(f)); }
        int n = 0; for (var c : x509.generateCertificates(new ByteArrayInputStream(all.toString().getBytes()))) store.setCertificateEntry("a" + n++, c);
        try (var o = Files.newOutputStream(Path.of("/ca/ca.p12"))) { store.store(o, "changeit".toCharArray()); }      // certificates only, nothing secret
        Files.writeString(Path.of("/ca/ca.pem"), all); say(n + " certificate authorities");
    }

    static void drivers() throws Exception {
        var follow = HttpClient.newBuilder().followRedirects(HttpClient.Redirect.NORMAL).connectTimeout(Duration.ofSeconds(20)).build();
        for (var d : chart().get("drivers")) {
            var url = URI.create(d.get("url").asText()); var name = Path.of(url.getPath()).getFileName().toString(); var to = Path.of("/plugins", name);
            var a = follow.send(HttpRequest.newBuilder(url).timeout(Duration.ofMinutes(5)).build(), HttpResponse.BodyHandlers.ofFile(to)); if (a.statusCode() != 200) fail(name + ": answer " + a.statusCode());
            var sum = HexFormat.of().formatHex(MessageDigest.getInstance("SHA-256").digest(Files.readAllBytes(to)));
            if (!sum.equalsIgnoreCase(d.get("sha256").asText())) { Files.delete(to); fail(name + ": the checksum is " + sum + ", not the one of the values"); } say("driver " + name);
        }
    }

    static void setup() throws Exception {
        base = "http://127.0.0.1:3000"; var c = chart(); waitForDatabase().close();
        for (int i = 0; ; i++) {      // Metabase brings its database up to date before it answers
            try { if (call("GET", "/readyz", null).ok()) break; } catch (IOException e) { /* not yet */ }
            if (i > 420) fail("Metabase did not start in 14 minutes"); Thread.sleep(2000);
        }
        var admin = c.get("admin"); var pw = secret("/secrets/admin-password"); var state = call("GET", "/api/session/properties", null).json();
        if (!state.path("has-user-setup").asBoolean()) {
            var a = call("POST", "/api/setup", object("token", state.path("setup-token").asText(), "user", object("first_name", admin.get("firstName"), "last_name", admin.get("lastName"), "email", admin.get("email"), "password", pw), "prefs", object("site_name", c.get("title"), "site_locale", c.get("language"))));
            if (!a.ok()) fail("the administrator was refused: " + cut(a.text)); session = a.json().get("id").asText(); say("Metabase is set up, administrator " + admin.get("email").asText());
        } else {
            var a = call("POST", "/api/session", object("username", admin.get("email"), "password", pw)); if (a.ok()) session = a.json().get("id").asText();
        }
        if (session == null) { if (!c.get("databases").isEmpty()) say("NOTE: the databases of the values were not applied: the administrator's password was changed in Metabase. Put the new one in the Secret."); }
        else { databases(c); call("DELETE", "/api/session", null); }
        try (var db = database(); var s = db.createStatement()) {      // what the web pods wait for
            s.execute("CREATE TABLE IF NOT EXISTS chart_setup (one int PRIMARY KEY DEFAULT 1 CHECK (one = 1), id text NOT NULL)");
            try (var p = db.prepareStatement("INSERT INTO chart_setup (id) VALUES (?) ON CONFLICT (one) DO UPDATE SET id = excluded.id")) { p.setString(1, env("SETUP_ID")); p.executeUpdate(); }
        }
        say("ready");
    }
    static void databases(JsonNode c) throws Exception {
        var there = new HashMap<String, JsonNode>(); for (var d : call("GET", "/api/database", null).json().get("data")) there.put(d.get("name").asText(), d);
        int i = 0, wrong = 0;
        for (var d : c.get("databases")) {
            var name = d.get("name").asText(); var details = (ObjectNode) d.get("details").deepCopy(); var file = Path.of("/databases/" + i++ + "/password"); if (Files.exists(file)) details.put("password", secret(file.toString()));
            if (details.path("ssl-mode").asText().startsWith("verify") && !details.has("ssl-root-cert-path")) details.put("ssl-root-cert-options", "local").put("ssl-root-cert-path", env("CA_FILE"));
            var body = object("name", name, "engine", d.get("engine"), "details", details, "is_full_sync", true, "is_on_demand", false); var old = there.get(name);
            var a = old == null ? call("POST", "/api/database", body) : call("PUT", "/api/database/" + old.get("id").asInt(), body);
            if (a.ok()) say("database " + name + (old == null ? " added" : " kept up to date")); else { wrong++; say("FAILED: database " + name + ": " + cut(a.text)); }
        }
        if (wrong > 0) fail(wrong + " of the databases could not be used, see above");
    }

    static void waitForSetup() throws Exception {
        String seen = "";
        for (int i = 0; i < 900; i++) {
            try (var db = waitForDatabase(); var s = db.createStatement(); var there = s.executeQuery("SELECT to_regclass('chart_setup') IS NOT NULL")) {
                there.next(); if (there.getBoolean(1)) try (var s2 = db.createStatement(); var r = s2.executeQuery("SELECT id FROM chart_setup")) { if (r.next() && r.getString(1).equals(env("SETUP_ID"))) return; } } catch (SQLException e) { seen = e.getMessage(); }
            if (i % 15 == 0) say("waiting for the setup job"); Thread.sleep(2000);
        }
        fail("the setup job did not finish in 30 minutes " + seen);
    }

    static boolean check(boolean ok, String what) { System.out.println((ok ? "ok " : "FAILED ") + what); bad |= !ok; return ok; }
    static void test() throws Exception {
        base = env("SERVICE_URL"); var c = chart(); var p = call("GET", "/api/session/properties", null).json();
        check(call("GET", "/", null).ok(), "the page answers");
        check(p.path("has-user-setup").asBoolean() && (p.path("setup-token").isMissingNode() || p.path("setup-token").isNull()), "the first setup is closed and its token is hidden");
        check(call("POST", "/api/setup", object("token", "00000000-0000-0000-0000-000000000000", "user", object("first_name", "x", "last_name", "x", "email", "x@example.com", "password", "Stranger-12345"), "prefs", object("site_name", "x"))).code / 100 == 4, "a stranger cannot set it up again");
        int q = call("GET", "/api/database", null).code; check(q == 401, "strangers see no data (" + q + ")");
        q = call("POST", "/api/session", object("username", "nobody@example.com", "password", "wrong-password-1")).code; check(q == 401, "a stranger's password is refused (" + q + ")");
        var a = call("POST", "/api/session", object("username", c.at("/admin/email"), "password", secret("/secrets/admin-password")));
        if (check(a.ok(), "the administrator signs in (" + a.code + "; not after a change of the password in Metabase)")) {
            session = a.json().get("id").asText(); var s = new HashMap<String, JsonNode>(); for (var x : call("GET", "/api/setting", null).json()) s.put(x.get("key").asText(), x);
            p = call("GET", "/api/session/properties", null).json(); check(p.path("site-name").asText().equals(c.get("title").asText()), "the title is " + p.path("site-name").asText());
            for (var e : c.get("doors").properties()) { var x = s.get(e.getKey()); var now = x == null ? null : x.get("value").isNull() ? x.get("is_env_setting").asBoolean() ? e.getValue() : x.get("default") : x.get("value"); check(now != null && now.asText().equals(e.getValue().asText()), e.getKey() + " = " + now); }
            for (var d : call("GET", "/api/database", null).json().get("data")) { var h = call("GET", "/api/database/" + d.get("id").asInt() + "/healthcheck", null); check(h.ok() && h.text.contains("\"ok\""), "database " + d.get("name").asText() + " answers " + (h.text.contains("\"ok\"") ? "" : cut(h.text))); }
            for (var d : c.get("databases")) { boolean f = false; for (var x : call("GET", "/api/database", null).json().get("data")) f |= x.get("name").equals(d.get("name")); check(f, "database " + d.get("name").asText() + " of the values is there"); }
            if (c.get("demo").asBoolean()) { boolean found = false; for (var x : call("GET", "/api/dashboard", null).json()) { if (!x.get("name").asText().contains("E-commerce")) continue; found = true; }
                check(found, "the example dashboard is there"); var r = call("POST", "/api/dataset", object("database", 1, "type", "native", "native", object("query", "select count(*) from orders"))); check(r.text.contains("18760"), "the example data has 18760 orders"); }
            call("DELETE", "/api/session", null);
        }
        System.exit(bad ? 1 : 0);
    }

    public static void main(String[] args) throws Exception {
        switch (args[0]) { case "authorities" -> authorities(); case "drivers" -> drivers(); case "setup" -> setup(); case "wait" -> waitForSetup(); case "test" -> test(); default -> fail("unknown: " + args[0]); }
        System.exit(0);
    }
}
