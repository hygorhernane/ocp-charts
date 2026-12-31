// helm test: the site through its Service, as a visitor and as somebody who should not get in.
const { config, say, ask } = require('/scripts/lib.js'), S = process.env.SERVICE_URL, api = '/ghost/api/admin', locals = process.env.LOCAL_SCRIPTS === 'true'; let bad = 0;
const check = (name, good, more = '') => { console.log(`${good ? 'ok' : 'FAILED'} ${name}${more ? ` (${more})` : ''}`); if (!good) bad++; };
const from = { 'X-Forwarded-For': process.env.TEST_FROM || '10.0.0.1' };
(async () => {
  const home = await ask(S, 'GET', '/'); check('the home page answers', home.status === 200, home.status);
  const about = await ask(S, 'GET', `${api}/site/`, { headers: from }); check('the site knows its own address', about.json?.site?.url?.replace(/\/$/, '') === config.url.replace(/\/$/, ''), `${about.json?.site?.url}, Ghost ${about.json?.site?.version}`);
  const others = [...home.text.matchAll(/<(?:script|link|img|iframe)[^>]+(?:src|href)="(https?:\/\/[^"/]+)/g)].map((m) => m[1]).filter((u) => u !== new URL(config.url).origin);
  if (locals) check('the home page loads nothing from other sites', others.length === 0, [...new Set(others)].join(' '));
  const script = home.text.match(/src="([^"]*(?:portal|sodo-search)[^"]*\.js)"/)?.[1];
  if (locals && script) { const r = await ask(S, 'GET', new URL(script).pathname); check('the scripts come from the site', r.status === 200 && /javascript/.test(r.headers['content-type']), `${new URL(script).pathname}: ${r.status} ${r.headers['content-type']}`); }
  const setup = await ask(S, 'POST', `${api}/authentication/setup/`, { headers: from, body: { setup: [{ name: 'Eve', email: 'eve@example.com', password: 'Not-so-fast-123', blogTitle: 'Mine' }] } }); check('nobody else can become the owner', setup.status === 403, setup.status);
  const users = await ask(S, 'GET', `${api}/users/`, { headers: from }); check('strangers cannot read the list of users', [401, 403].includes(users.status), users.status);
  const wrong = await ask(S, 'POST', `${api}/session/`, { headers: from, body: { username: 'nobody@example.com', password: 'wrong-password-1' } }); check('a wrong sign-in is refused', [403, 404, 422, 429].includes(wrong.status), wrong.status);
  process.exit(bad ? 1 : 0);
})().catch((e) => { say(e.stack); process.exit(1); });
