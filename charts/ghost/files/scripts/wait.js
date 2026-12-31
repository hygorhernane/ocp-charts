// The site opens when it has an owner: otherwise the first visitor of /ghost could become it.
const { say, sleep, fail, database, hasOwner } = require('/scripts/lib.js');
(async () => {
  const db = await database();
  for (let i = 0; !(await hasOwner(db)); i++) { if (i % 6 === 0) say('waiting for the setup job, which makes the administrator'); if (i > 180) fail('no administrator after 15 minutes: read the log of the setup job'); await sleep(5); }
  say('the site has its owner'); await db.end();
})().catch((e) => fail(e.message));
