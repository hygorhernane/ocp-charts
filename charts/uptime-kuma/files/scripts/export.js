// Prints the monitors, notifications and status pages that exist now, ready for "kuma:" in the values. Passwords are not
// printed: each appears as $(NAME), for the Secret kuma.variables.existingSecret; the list of names is at the end.
//   kubectl exec <pod> -- node /scripts/export.js
// Uptime Kuma writes its log to the same place: send that to stderr, so that the output can go straight into a file.
for (const k of ["log", "info", "warn", "debug"]) console[k] = console.error;
const out = (t) => process.stdout.write(t + "\n");
process.chdir("/app");
const { R } = require("/app/node_modules/redbean-node"), Database = require("/app/server/database"), { usual } = require("/scripts/lib.js");
const secrets = [];
const hidden = /pass|secret|token|webhook|credential|privatekey|tlskey|apikey|sasl|^headers$|connectionstring/i;
const skip = ["id", "path", "pathName", "parent", "childrenIDs", "weight", "active", "forceInactive", "dns_last_result", "notificationIDList",
    "tags", "includeSensitiveData", "maintenance", "screenshot", "proxyId", "docker_host", "remote_browser", "applyExisting", "isDefault"];
// Fields that every monitor has in the database, but only these types use.
const only = { packetSize: ["ping"], ping_numeric: ["ping"], ping_count: ["ping"], ping_per_request_timeout: ["ping"], snmpVersion: ["snmp"] };
const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);
const empty = (v) => v === null || v === undefined || v === "" || (Array.isArray(v) && !v.length);

// Only what differs from the usual, and no passwords.
const tidy = (o, extra = []) => {
    const r = {};
    for (const [k, v] of Object.entries(o)) {
        if (skip.includes(k) || extra.includes(k) || (only[k] && !only[k].includes(o.type)) || empty(v) || (v === false && !usual[k]) || same(v, usual[k])) continue;
        const name = `${o.name}_${k}`.toUpperCase().replace(/[^A-Z0-9]+/g, "_");
        if (hidden.test(k) || (typeof v === "string" && /:\/\/[^/@]+:[^/@]+@/.test(v))) {
            secrets.push(name);
            r[k] = "$(" + name + ")";
        } else r[k] = typeof v === "string" ? v.split("$(").join("$$(") : v;
    }
    return r;
};
// Lists as YAML, one entry a line; JSON is valid YAML.
const print = (title, list) => out(`  ${title}:${list.length ? "" : " []"}` + list.map((x) => "\n    - " + JSON.stringify(x)).join(""));

(async () => {
    Database.initDataDir({});
    await Database.connect(false, true, true);
    const notes = await R.find("notification", " 1 = 1 ORDER BY id "), rows = await R.find("monitor", " 1 = 1 ORDER BY id ");
    const names = Object.fromEntries(rows.map((m) => [m.id, m.name]));
    const Monitor = require("/app/server/model/monitor");
    const data = await Monitor.preparePreloadData(rows.map((m) => ({ id: m.id, active: m.active, name: m.name })));
    out("kuma:");
    print("notifications", notes.map((n) => ({ name: n.name, ...tidy({ ...JSON.parse(n.config), name: n.name }), ...(n.is_default ? { isDefault: true } : {}) })));
    const usualNotes = notes.filter((n) => n.is_default).map((n) => n.id).sort();
    print("monitors", rows.map((m) => {
        const o = m.toJSON(data, true), derived = [];
        if (o.retryInterval === o.interval) derived.push("retryInterval");
        if (o.timeout === Math.floor(o.interval * 0.8)) derived.push("timeout");
        const r = { name: o.name, type: o.type, ...tidy(o, derived) };
        if (m.parent) r.group = names[m.parent];
        if (!m.active) r.active = false;
        if (o.tags.length) r.tags = Object.fromEntries(o.tags.map((t) => [t.name, t.value]));
        const told = Object.keys(o.notificationIDList).map(Number).sort();
        if (!same(told, usualNotes)) r.notifications = notes.filter((n) => told.includes(n.id)).map((n) => n.name);
        return r;
    }));
    const pages = [];
    for (const p of await R.find("status_page", " 1 = 1 ORDER BY id ")) {
        const page = { slug: p.slug, title: p.title, groups: [] };
        if (p.description) page.description = p.description;
        if (p.footer_text) page.footerText = p.footer_text;
        if (p.theme !== "auto") page.theme = p.theme;
        for (const g of await R.find("group", " public = 1 AND status_page_id = ? ORDER BY weight ", [p.id])) {
            const list = await R.getAll("SELECT monitor_id FROM monitor_group WHERE group_id = ? ORDER BY weight", [g.id]);
            page.groups.push({ name: g.name, monitors: list.map((x) => names[x.monitor_id]) });
        }
        pages.push(page);
    }
    print("statusPages", pages);
    if (secrets.length) out("# Keys for the Secret of kuma.variables.existingSecret: " + secrets.join(", "));
    await Database.close();
    process.exit(0);
})().catch((e) => {
    console.error(e.message);
    process.exit(1);
});
