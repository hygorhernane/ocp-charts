// Starts Renovate, with the company's certificate authorities if there are any, and says at the end what came out.
const fs = require("fs"), path = require("path"), { spawn } = require("child_process");
const main = "/opt/renovate/node_modules/renovate/dist/renovate.js";
const env = { ...process.env, RENOVATE_CONFIG_FILE: "/scripts/config.cjs" };
exports.authorities = () => {
    if (!fs.existsSync("/ca-sources")) return "";
    const own = fs.readdirSync("/ca-sources").filter((f) => /\.(crt|pem)$/.test(f)).map((f) => fs.readFileSync(path.join("/ca-sources", f), "utf8"));
    fs.writeFileSync("/tmp/ca.pem", [fs.readFileSync("/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem", "utf8"), ...own].join("\n"));
    return "/tmp/ca.pem";
};
if (require.main === module) {
    try {
        require("/scripts/config.cjs"); // a mistake in the values is said here, in one line
    } catch (e) {
        console.error(e.message);
        process.exit(1);
    }
    const ca = exports.authorities();
    if (ca) Object.assign(env, { NODE_EXTRA_CA_CERTS: ca, SSL_CERT_FILE: ca, GIT_SSL_CAINFO: ca });
    const p = spawn(process.execPath, [main], { env, stdio: ["ignore", "pipe", "inherit"] });
    const seen = new Set(), bad = [];
    let rest = "";
    p.stdout.on("data", (d) => {
        process.stdout.write(d);
        const lines = (rest + d).split("\n");
        rest = lines.pop();
        for (const l of lines) {
            if (!l.startsWith("{")) continue;
            try {
                const o = JSON.parse(l);
                if (o.repository) seen.add(o.repository);
                if (o.level >= 50) {
                    const why = o.errorMessage || o.err?.message || "";
                    bad.push(`${o.repository ? o.repository + ": " : ""}${o.msg}${why && ` (${why}${/^Authentication failure/.test(why) ? ": is the token right, and not expired?" : ""})`}`);
                }
            } catch {}
        }
    });
    for (const s of ["SIGTERM", "SIGINT"]) process.on(s, () => p.kill(s));
    p.on("close", (code) => {
        console.log(`chart: ${seen.size} project(s) looked through${bad.length ? `, ${bad.length} error(s): ${[...new Set(bad)].slice(0, 5).join("; ").slice(0, 1500)}` : ", no errors"}`);
        process.exit(code ?? 1);
    });
}
