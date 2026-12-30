// Runs before Uptime Kuma opens its door. Starts the server for this pod only, makes the administrator, writes the
// monitors, notifications and status pages of the chart's values, and stops the server again. So nobody else can ever
// take the first account.
const fs = require("fs"), { randomBytes } = require("crypto"), { spawn, execFileSync } = require("child_process");
const { connect, sleep, usual } = require("/scripts/lib.js");
const say = (...a) => console.log("chart:", ...a);
const secret = (k) => fs.readFileSync("/secrets/" + k, "utf8").replace(/\r?\n$/, "");

// $(NAME) in a text is replaced with the key NAME of the Secret kuma.variables.existingSecret; $$(NAME) stands for the text itself.
const fill = (x) =>
    typeof x === "string"
        ? x.replace(/\$?\$\(([A-Za-z0-9_.-]+)\)/g, (all, k) => {
              if (all.startsWith("$$")) return all.slice(1);
              if (!fs.existsSync("/variables/" + k)) throw new Error(`$(${k}): the Secret kuma.variables.existingSecret has no key ${k}`);
              return fs.readFileSync("/variables/" + k, "utf8").replace(/\r?\n$/, "");
          })
        : Array.isArray(x) ? x.map(fill)
        : x && typeof x === "object" ? Object.fromEntries(Object.entries(x).map(([k, v]) => [k, fill(v)])) : x;

const colours = ["#4B5563", "#DC2626", "#D97706", "#059669", "#2563EB", "#4F46E5", "#7C3AED", "#DB2777"];

(async () => {
    const plan = fill(JSON.parse(fs.readFileSync("/settings/kuma.json", "utf8")));

    // Changing the database would start with an empty one, without a word. So the volume remembers which one it was.
    const kind = process.env.UPTIME_KUMA_DB_TYPE, known = "/app/data/db-config.json";
    const before = fs.existsSync(known) ? JSON.parse(fs.readFileSync(known, "utf8")).type : kind;
    if (before !== kind) throw new Error(`this volume belongs to an installation with ${before}, and database.mode now asks for ${kind}. Nothing was changed. Go back with: helm rollback`);

    if (fs.existsSync("/ca-sources")) {
        const files = fs.readdirSync("/ca-sources").filter((f) => /\.(crt|pem)$/.test(f)).sort();
        fs.writeFileSync("/config/ca.pem", files.map((f) => fs.readFileSync("/ca-sources/" + f, "utf8").trim() + "\n").join(""));
        say(`certificate authorities added from ${files.length} file(s)`);
    }

    const tail = [];
    const server = spawn("node", ["server/server.js"], { cwd: "/app", env: { ...process.env, UPTIME_KUMA_HOST: "127.0.0.1" } });
    for (const o of [server.stdout, server.stderr]) o.on("data", (d) => (tail.push(...String(d).split("\n").filter(Boolean)), tail.splice(0, tail.length - 40)));
    let over = false;
    server.on("exit", (c) => { if (!over) { console.log(tail.join("\n")); say(`the server stopped by itself, code ${c}`); process.exit(1); } });
    const stop = () => new Promise((r) => ((over = true), server.on("exit", r), server.kill("SIGTERM"), setTimeout(() => server.kill("SIGKILL"), 25000).unref()));
    try {
        const { s, call, lists } = await connect("http://127.0.0.1:3001", 900); // the first start after an update can rebuild tables
        if (await call("needSetup")) await call("setup", secret("admin-user"), secret("admin-password")), say("administrator made");
        const t = JSON.parse(String(execFileSync("node", ["/scripts/account.js"], { stdio: ["ignore", "pipe", "inherit"] })).split("\nTICKET ")[1].split("\n")[0]);
        if (t.changed.length) say(`administrator: ${t.changed.join(" and ")} taken from the Secret`);
        await call("loginByToken", t.token);
        for (let i = 0; i < 100 && !(lists.monitorList && lists.notificationList && lists.statusPageList); i++) await sleep(100);

        if (plan.timezone) s.emit("initServerTimezone", plan.timezone); // otherwise the first browser decides
        const now = (await call("getSettings")).data;
        await call("setSettings", { ...now, ...plan.settings, ...(plan.timezone ? { serverTimezone: plan.timezone } : {}), disableAuth: false }, "");

        const notes = {}, byDefault = [];
        for (const n of lists.notificationList || []) notes[n.name] = n.id;
        for (const n of plan.notifications) {
            const r = await call("addNotification", { applyExisting: false, isDefault: false, ...n }, notes[n.name] || null);
            notes[n.name] = r.id;
            if (n.isDefault) byDefault.push(n.name);
        }

        const have = {};
        for (const m of Object.values(lists.monitorList || {})) have[m.name] = m;
        const tags = {};
        for (const x of (await call("getTags")).tags) tags[x.name] = x.id;
        const named = new Set(plan.monitors.map((m) => m.name));
        const groups = [...new Set(plan.monitors.map((m) => m.group).filter((g) => g && !named.has(g) && !have[g]))].map((name) => ({ name, type: "group", notifications: [] }));
        const order = [...groups, ...plan.monitors.filter((m) => m.type === "group" && !m.group), ...plan.monitors.filter((m) => m.type === "group" && m.group), ...plan.monitors.filter((m) => m.type !== "group")];
        const ids = Object.fromEntries(Object.entries(have).map(([n, m]) => [n, m.id]));
        for (const { group, notifications, tags: want = {}, ...m } of order) {
            const f = { ...usual, retryInterval: m.interval || 60, timeout: Math.floor((m.interval || 60) * 0.8), ...m };
            f.parent = group ? ids[group] : null;
            f.notificationIDList = {};
            for (const n of notifications || byDefault) {
                if (!notes[n]) throw new Error(`monitor "${m.name}": there is no notification "${n}"`);
                f.notificationIDList[notes[n]] = true;
            }
            const old = have[m.name];
            if (m.type === "push" && !m.pushToken) f.pushToken = (old && old.pushToken) || randomBytes(16).toString("hex");
            try {
                ids[m.name] = (await call(old ? "editMonitor" : "add", old ? { ...f, id: old.id } : f)).monitorID;
                if (old && !!old.active !== (m.active !== false)) await call(m.active === false ? "pauseMonitor" : "resumeMonitor", old.id);
            } catch (e) {
                throw new Error(`monitor "${m.name}": ${e.message}`);
            }
            for (const x of (old && old.tags) || []) if (String(want[x.name] ?? "\0") !== x.value) await call("deleteMonitorTag", x.tag_id, old.id, x.value);
            for (const [n, v] of Object.entries(want)) {
                if (!tags[n]) tags[n] = (await call("addTag", { name: n, color: colours[Object.keys(tags).length % colours.length] })).tag.id;
                if (!((old && old.tags) || []).some((x) => x.name === n && x.value === String(v))) await call("addMonitorTag", tags[n], ids[m.name], String(v));
            }
        }

        const pages = new Set(Object.values(lists.statusPageList || {}).map((p) => p.slug));
        for (const { groups: g = [], logo = "/icon.svg", ...p } of plan.statusPages) {
            if (!pages.has(p.slug)) await call("addStatusPage", p.title, p.slug);
            const list = g.map((x) => ({
                name: x.name,
                monitorList: x.monitors.map((n) => {
                    if (!ids[n]) throw new Error(`status page "${p.slug}": there is no monitor "${n}"`);
                    return { id: ids[n] };
                }),
            }));
            await call("saveStatusPage", p.slug, {
                description: "", theme: "auto", autoRefreshInterval: 300, showTags: false, footerText: "", customCSS: "", showPoweredBy: false, rssTitle: "",
                showOnlyLastHeartbeat: false, showCertificateExpiry: false, analyticsId: null, analyticsScriptUrl: null, analyticsType: null, domainNameList: [], ...p,
            }, logo, list);
        }
        say(`${plan.monitors.length} monitors, ${plan.notifications.length} notifications and ${plan.statusPages.length} status pages from the values are in place`);
        await stop();
        process.exit(0);
    } catch (e) {
        over = true;
        console.log(tail.join("\n"));
        say("FAILED:", e.message);
        await stop();
        process.exit(1);
    }
})().catch((e) => (say("FAILED:", e.message), process.exit(1)));
