// The demo: Renovate looks through a small example project with old versions, in this pod only, and this prints what it found.
// It needs no Git server and no token, and it changes nothing.
const fs = require("fs"), { execFileSync, spawnSync } = require("child_process");
const { authorities } = require("/scripts/run.cjs");
const dir = "/tmp/example";
fs.mkdirSync(dir, { recursive: true });
for (const f of fs.readdirSync("/demo").filter((f) => !f.startsWith("."))) fs.copyFileSync("/demo/" + f, `${dir}/${f}`);
execFileSync("git", ["init", "-q"], { cwd: dir });
execFileSync("git", ["add", "."], { cwd: dir });
const ca = authorities();
const r = spawnSync(process.execPath, ["/opt/renovate/node_modules/renovate/dist/renovate.js", "--platform=local", "--dry-run=lookup"], {
    cwd: dir, encoding: "utf8", maxBuffer: 1e9,
    env: { ...process.env, LOG_LEVEL: "debug", LOG_FORMAT: "json", ...(ca ? { NODE_EXTRA_CA_CERTS: ca, SSL_CERT_FILE: ca } : {}) },
});
const logs = r.stdout.split("\n").filter((l) => l.startsWith("{")).map((l) => JSON.parse(l));
const found = logs.find((l) => l.msg === "packageFiles with updates");
if (r.status !== 0 || !found) {
    console.error("chart: FAILED: " + (logs.filter((l) => l.level >= 40).map((l) => l.msg).join("; ") || r.stderr || "Renovate found nothing").slice(0, 1500));
    process.exit(1);
}
const rows = [["FILE", "SOFTWARE", "NOW", "NEWER VERSIONS"]];
for (const files of Object.values(found.config))
    for (const f of files)
        for (const d of f.deps || [])
            rows.push([f.packageFile, d.depName, d.currentValue || "", (d.updates || []).map((u) => `${u.newVersion || u.newValue} (${u.updateType})`).join(", ") || (d.warnings?.length ? "could not be looked up" : "none")]);
const width = [0, 1, 2].map((i) => Math.max(...rows.map((x) => String(x[i]).length)));
console.log(rows.map((x) => "  " + x.map((v, i) => String(v).padEnd(width[i] || 0)).join("  ").trimEnd()).join("\n"));
console.log("chart: with a Git server and a token, Renovate would open one merge request for each of these. Nothing was changed.");
