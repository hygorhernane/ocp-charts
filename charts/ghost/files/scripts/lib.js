// Shared by the chart's scripts: settings, database, requests.
const fs = require('fs'), http = require('http'), need = require('module').createRequire('/opt/ghost/index.js');
const config = JSON.parse(fs.readFileSync('/opt/ghost/config.production.json')), secret = (n) => fs.readFileSync(`/secrets/${n}`, 'utf8').replace(/[\r\n]+$/, '');
const ca = fs.existsSync('/secrets/db-ca.crt') ? { ca: secret('db-ca.crt') } : {}, link = config.database.connection;
const say = (t) => console.log(`chart: ${t}`), sleep = (s) => new Promise((r) => setTimeout(r, s * 1000)), fail = (t) => { say(`FAILED: ${t}`); process.exit(1); };
async function database(minutes = 10) {
  for (const end = Date.now() + minutes * 60000; ;) {
    try { return await need('mysql2/promise').createConnection({ ...link, ...(link.ssl && { ssl: { ...link.ssl, ...ca } }), password: secret('db-password'), connectTimeout: 8000 }); }
    catch (e) { say(`waiting for the database: ${e.message}`); if (Date.now() > end) fail('the database does not answer'); await sleep(3); }
  }
}
// The owner exists from the start, but sleeps until somebody has given a name, an address and a password.
async function hasOwner(db) {
  try { const [r] = await db.query("SELECT u.status FROM users u JOIN roles_users x ON x.user_id = u.id JOIN roles r ON r.id = x.role_id WHERE r.name = 'Owner'"); return r.length > 0 && r[0].status !== 'inactive'; }
  catch (e) { if (e.code === 'ER_NO_SUCH_TABLE') return false; throw e; }
}
const site = new URL(config.url);
function ask(base, method, path, { body, headers = {} } = {}) {
  return new Promise((done) => {
    const data = body === undefined ? undefined : JSON.stringify(body), u = new URL(base);
    const r = http.request({ host: u.hostname, port: u.port, method, path, timeout: 60000, headers: { Host: site.host, 'X-Forwarded-Proto': site.protocol.slice(0, -1), Origin: site.origin, ...(data && { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data) }), ...headers } }, (a) => {
      let t = ''; a.setEncoding('utf8'); a.on('data', (d) => (t += d)); a.on('end', () => { let json = null; try { json = JSON.parse(t); } catch { } done({ status: a.statusCode, headers: a.headers, text: t, json, error: json?.errors?.[0] }); });
    });
    r.on('timeout', () => r.destroy(new Error('no answer in 60 seconds'))); r.on('error', (e) => done({ status: 0, headers: {}, text: e.message, json: null })); if (data) r.write(data); r.end();
  });
}
module.exports = { fs, config, secret, say, sleep, fail, database, hasOwner, ask, need };
