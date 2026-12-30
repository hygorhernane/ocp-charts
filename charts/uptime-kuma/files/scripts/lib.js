// Used by the other programs. connect() talks to Uptime Kuma the way its web page does: over Socket.IO.
exports.sleep = (ms) => new Promise((r) => setTimeout(r, ms));
exports.connect = (url, seconds) =>
    new Promise((ok, no) => {
        const s = require("/app/node_modules/socket.io-client").io(url, { transports: ["websocket"], reconnectionDelay: 500, reconnectionDelayMax: 1000 });
        const lists = {};
        for (const l of ["monitorList", "notificationList", "statusPageList"]) s.on(l, (x) => (lists[l] = x));
        s.on("updateMonitorIntoList", (x) => (lists.monitorList = { ...lists.monitorList, ...x }));
        const late = setTimeout(() => (s.close(), no(new Error(`no answer from ${url} in ${seconds} s`))), seconds * 1000);
        // One command and its answer. The server answers true, false, or an object with "ok".
        const call = (...a) =>
            new Promise((done, bad) => {
                const t = setTimeout(() => bad(new Error(`${a[0]}: no answer in 60 s`)), 60000);
                s.emit(...a, (r) => (clearTimeout(t), typeof r !== "object" || r.ok ? done(r) : bad(new Error(`${a[0]}: ${r.msg || JSON.stringify(r)}`))));
            });
        s.once("info", async () => (clearTimeout(late), await exports.sleep(500), ok({ s, call, lists }))); // it listens a moment after this message
    });

// What Uptime Kuma's own page fills in for a new monitor.
exports.usual = {
    type: "http", parent: null, url: "https://", method: "GET", ipFamily: null, interval: 60, resendInterval: 0, maxretries: 0,
    retryOnlyOnStatusCodeFailure: false, ignoreTls: false, upsideDown: false, expiryNotification: false, domainExpiryNotification: false,
    maxredirects: 10, accepted_statuscodes: ["200-299"], saveResponse: false, saveErrorResponse: true, responseMaxLength: 1024,
    dns_resolve_type: "A", dns_resolve_server: "", docker_container: "", docker_host: null, proxyId: null, basic_auth_user: "",
    basic_auth_pass: "", bearer_token: "", mqttUsername: "", mqttPassword: "", mqttTopic: "", mqttWebsocketPath: "",
    mqttSuccessMessage: "", mqttCheckType: "keyword", authMethod: null, oauth_auth_method: "client_secret_basic", httpBodyEncoding: "json",
    kafkaProducerBrokers: [], kafkaProducerSaslOptions: { mechanism: "None" }, cacheBust: false, kafkaProducerSsl: false,
    kafkaProducerAllowAutoTopicCreation: false, gamedigGivenPortOnly: true, gamedigToken: "", remote_browser: null, screenshot_delay: 0,
    rabbitmqNodes: [], rabbitmqUsername: "", rabbitmqPassword: "", conditions: [], system_service_name: "", sshAuthMethod: "password",
    ntpStratumThreshold: 5, ntpTimeOffsetThreshold: 1000, ntpRootDispersionThreshold: 500,
};
