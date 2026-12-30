// Renovate's settings: those of the values, with every $(NAME) replaced by the key NAME of the Secret renovate.variables.
// $$(NAME) stays as the text $(NAME). Passwords are read from files and never appear in the pod's description.
const fs = require("fs");
const read = (f) => (fs.existsSync(f) ? fs.readFileSync(f, "utf8").trim() : "");
const fill = (x) => {
    if (typeof x === "string")
        return x.replace(/\$?\$\(([A-Za-z0-9_.-]+)\)/g, (all, name) => {
            if (all.startsWith("$$")) return all.slice(1);
            const v = read("/variables/" + name);
            if (!v) throw new Error(`chart: FAILED: the values use $(${name}), but the Secret of renovate.variables.existingSecret has no key ${name}`);
            return v;
        });
    if (Array.isArray(x)) return x.map(fill);
    if (x && typeof x === "object") return Object.fromEntries(Object.entries(x).map(([k, v]) => [k, fill(v)]));
    return x;
};
const c = fill(JSON.parse(fs.readFileSync("/settings/renovate.json", "utf8")));
c.token = read("/secrets/renovate-token");
const github = read("/secrets/github-com-token");
if (github) c.hostRules = [...(c.hostRules || []), { hostType: "github", matchHost: "github.com", token: github }];
const cache = read("/cache-secret/cache-password");
if (c.redisUrl && cache) c.redisUrl = c.redisUrl.replace("://", "://:" + encodeURIComponent(cache) + "@");
module.exports = c;
