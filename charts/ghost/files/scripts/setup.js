// First installation: tables, settings, administrator, and the demo's posts. Ghost runs inside this pod only while that happens. Later: nothing.
const { spawn } = require('child_process'), { fs, secret, say, sleep, fail, database, hasOwner, ask } = require('/scripts/lib.js');
const want = JSON.parse(fs.readFileSync('/chart/first-time.json')), own = 'http://127.0.0.1:2368', api = '/ghost/api/admin';
(async () => {
  const db = await database();
  if (await hasOwner(db)) { say('the site has an owner already; nothing to do'); return db.end(); }
  const ghost = spawn(process.execPath, ['/usr/local/lib/ghost/entrypoint.js', 'node', 'index.js'], { cwd: '/opt/ghost', stdio: 'inherit', env: { ...process.env, security__staffDeviceVerification: 'false', mail__transport: 'stub' } });
  const over = new Promise((r) => ghost.on('exit', r)); let gone = false; over.then(() => (gone = true));
  for (let i = 0; (await ask(own, 'GET', `${api}/site/`)).status !== 200; i++) { if (gone) fail('Ghost stopped; the reason is above'); if (i > 300) fail('Ghost did not start in 10 minutes'); await sleep(2); }
  // Settings first, the owner last: the site stays closed until everything is as wanted.
  for (const [key, value] of Object.entries(want.settings)) { const [r] = await db.execute('UPDATE settings SET value = ? WHERE `key` = ?', [String(value), key]); if (r.affectedRows !== 1) say(`this Ghost has no setting "${key}"`); }
  // Ghost's own pictures for a new site come from ghost.org, which would then see every visitor.
  await db.query("UPDATE settings SET value = '' WHERE `key` = 'cover_image' AND value LIKE 'https://static.ghost.org/%'"); await db.query("UPDATE posts SET feature_image = NULL WHERE feature_image LIKE 'https://static.ghost.org/%'");
  const me = { email: want.email, password: secret('admin-password') }, end = Date.now() + 25 * 60000;
  for (;;) {
    const r = await ask(own, 'POST', `${api}/authentication/setup/`, { body: { setup: [{ name: want.name, ...me, blogTitle: want.title }] } }); if (r.status === 201) break;
    say(`Ghost does not take the administrator: ${r.error ? `${r.error.message} ${r.error.context ?? ''}` : r.text.slice(0, 300)}`);
    if (r.status !== 422) { ghost.kill(); await over; fail('that is all'); }
    // Usually the password. A changed Secret arrives here by itself, so nobody has to delete this Job.
    say('a password needs 10 characters or more, without words such as "password" or the name of the site. Correct admin-password in the Secret; this job waits for it');
    while (secret('admin-password') === me.password) { if (gone || Date.now() > end) { ghost.kill(); await over; fail('no other password came'); } await sleep(5); }
    me.password = secret('admin-password');
  }
  await db.execute("UPDATE settings SET value = ? WHERE `key` = 'description'", [want.settings.description]);
  say(`administrator ${want.email} is made`);
  if (want.demo) await require('/scripts/demo.js')({ ask: (m, p, o) => ask(own, m, api + p, o), me, say });
  ghost.kill(); await over; await db.end(); say('done');
})().catch((e) => fail(e.stack));
