// helm test: is the door closed for strangers, and is everything of the values there?
const fs = require("fs"), { connect } = require("/scripts/lib.js");
const secret = (k) => fs.readFileSync("/secrets/" + k, "utf8").replace(/\r?\n$/, "");
const url = process.env.KUMA, plan = JSON.parse(fs.readFileSync("/settings/kuma.json", "utf8"));
let bad = 0;
const check = (ok, text) => (console.log(ok ? "ok      " + text : "FAILED  " + text), (bad += !ok));
const get = async (path, auth) => { const r = await fetch(url + path, { redirect: "manual", headers: auth ? { Authorization: "Basic " + Buffer.from(auth).toString("base64") } : {} }); return [r.status, await r.text()]; };
(async () => {
    const user = secret("admin-user"), password = secret("admin-password");
    check((await get("/api/entry-page"))[0] === 200, "Uptime Kuma answers");
    const { call, lists } = await connect(url, 60);
    check(!(await call("needSetup")) && (await call("setup", "somebody", "Some-Passw0rd-1").catch(() => "closed")) === "closed", "nobody else can make a first account");
    check((await call("getMonitorList").catch(() => "closed")) === "closed", "monitors are not shown without a sign-in");
    check((await call("login", { username: user, password: "wrong-" + password, token: "" }).catch(() => "closed")) === "closed", "wrong password: refused");
    const factor = await call("login", { username: user, password, token: "" }).then(() => false).catch((e) => (/tokenRequired/.test(e.message) ? "2FA" : e.message));
    check(!factor || factor === "2FA", factor === "2FA" ? "the administrator's password is right; a second factor is on" : "the administrator signs in" + (factor ? ": " + factor : ""));
    if (!factor) {
        const names = new Set(Object.values(lists.monitorList || {}).map((m) => m.name)), missing = plan.monitors.filter((m) => !names.has(m.name)).map((m) => m.name);
        check(!missing.length, missing.length ? `monitors are missing: ${missing.join(", ")}` : `${plan.monitors.length} monitors of the values are there`);
    }
    check((await get("/metrics"))[0] === 401, "the numbers for Prometheus are closed");
    const [code, text] = await get("/metrics", `${user}:${password}`);
    if (process.env.METRICS === "true") check(code === 200 && text.includes("# HELP monitor_status"), "the numbers for Prometheus with the password");
    for (const p of plan.statusPages) { const [c, t] = await get("/api/status-page/" + p.slug); check(c === 200 && JSON.parse(t).config.title === p.title, `status page ${p.slug}`); }
    process.exit(bad ? 1 : 0);
})().catch((e) => (console.log("FAILED ", e.message), process.exit(1)));
