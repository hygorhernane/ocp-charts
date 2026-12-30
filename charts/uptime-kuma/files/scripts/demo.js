// The example: a small shop with a page, a stock service, and a payment service that is broken on purpose.
const answer = { "/": [200, "text/html", "<title>Coffee shop</title><h1>Coffee shop</h1><p>Open until 18:00.</p>"], "/stock": [200, "application/json", '{"espresso":120,"filter":80}'], "/payment": [503, "text/plain", "The bank does not answer"] };
const http = require("http").createServer((q, r) => { const a = answer[q.url] || [404, "text/plain", "not found"]; setTimeout(() => (r.writeHead(a[0], { "Content-Type": a[1] }), r.end(a[2])), 20 + Math.random() * 120); });
http.listen(8080, () => console.log("the shop is open"));
process.on("SIGTERM", () => process.exit(0));
