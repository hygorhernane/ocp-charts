// helm test: do the settings load, and does the Git server know the token?
const { authorities } = require("/scripts/run.cjs"), { spawnSync } = require("child_process");
if (!process.env.NODE_EXTRA_CA_CERTS && authorities()) {
    // Node reads its certificate authorities only when it starts
    const r = spawnSync(process.execPath, [__filename], { stdio: "inherit", env: { ...process.env, NODE_EXTRA_CA_CERTS: "/tmp/ca.pem" } });
    process.exit(r.status ?? 1);
}
let bad = 0;
const say = (ok, t) => (console.log((ok ? "ok " : "FAILED ") + t), ok || (bad = 1));
(async () => {
    const v = spawnSync(process.execPath, ["/opt/renovate/node_modules/renovate/dist/renovate.js", "--version"], { encoding: "utf8" });
    say(v.status === 0, "Renovate " + v.stdout.trim());
    if (process.env.HAS_TOKEN !== "true") return say(true, "demo only: no Git server to ask");
    const c = require("/scripts/config.cjs");
    say(true, `settings: ${c.platform}, ${c.autodiscover ? "all projects the account may change" : c.repositories.length + " project(s)"}${c.dryRun ? ", dry run" : ""}`);
    const base = (c.endpoint || { github: "https://api.github.com/", gitlab: "https://gitlab.com/api/v4/" }[c.platform] || "").replace(/\/*$/, "/");
    const ask = {
        github: [base + "user", { authorization: "Bearer " + c.token }, "login"],
        gitlab: [base + "user", { "private-token": c.token }, "username"],
        gitea: [base.replace(/(api\/v1\/)?$/, "api/v1/") + "user", { authorization: "token " + c.token }, "login"],
    };
    const [url, headers, field] = ask[c.platform === "forgejo" ? "gitea" : c.platform] || [];
    if (!url) return say(true, `${c.platform}: the token is not checked here; see the first run`);
    try {
        const r = await fetch(url, { headers: { ...headers, "user-agent": "renovate" }, signal: AbortSignal.timeout(20000) });
        const o = r.ok ? await r.json() : {};
        say(r.ok && o[field], `${new URL(url).host} knows the token: ${r.ok ? "account " + o[field] : "answer " + r.status}`);
    } catch (e) {
        say(false, `${url}: ${e.cause?.message || e.message}`);
    }
})().catch((e) => say(false, e.message)).finally(() => process.exit(bad));
