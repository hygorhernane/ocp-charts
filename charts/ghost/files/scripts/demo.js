// Example posts for a first look.
module.exports = async ({ ask, me, say }) => {
  const s = await ask('POST', '/session/', { body: { username: me.email, password: me.password } }), headers = { Cookie: (s.headers['set-cookie'] ?? []).map((c) => c.split(';')[0]).join('; ') };
  if (s.status !== 201) return say(`no example posts: sign-in answered ${s.status}`);
  const p = (...t) => t.map((x) => `<p>${x}</p>`).join('');
  const posts = [
    ['The library opens on Saturdays', ['News'], 'From next week, the reading room is open on Saturdays from 9:00 to 13:00.', p('From next week, the reading room is open on Saturdays from 9:00 to 13:00. The children\'s corner has new books, and there is a table for board games.') + '<h2>What changes</h2><ul><li>Saturday: 9:00 to 13:00</li><li>Monday to Friday: as before</li><li>Returns box: day and night</li></ul>'],
    ['How we moved our site to OpenShift', ['Technology'], 'One pod for the site, one for the database, and a backup every night.', p('Our site now runs on OpenShift. The move took an afternoon, and most of that was coffee.') + '<h2>What we use</h2><ol><li>Ghost for the texts</li><li>MySQL for the data</li><li>A backup every night, tried out once a month</li></ol><blockquote>A backup that nobody has restored is only a hope.</blockquote>'],
    ['Five trees of our park', ['Nature'], 'A short walk past the oldest trees, with a map for children.', p('The oldest tree of the park is a lime tree of about 180 years. Here are five trees worth a walk.') + '<table><tr><th>Tree</th><th>Age</th></tr><tr><td>Lime</td><td>180 years</td></tr><tr><td>Oak</td><td>150 years</td></tr><tr><td>Beech</td><td>120 years</td></tr><tr><td>Maple</td><td>80 years</td></tr><tr><td>Birch</td><td>45 years</td></tr></table>'],
    ['Budget 2027 in ten minutes', ['News', 'City'], 'Where the money comes from and where it goes, without tables of forty columns.', p('Every year the budget has more than 300 pages. This is the version for people with ten minutes.', 'Half of the money goes to schools and roads. The largest new item is the repair of the old bridge.')],
    ['Write to us', ['City'], 'Questions, ideas and complaints reach a person, not a machine.', p('Questions, ideas and complaints reach a person, not a machine. We answer within three working days.', '<strong>This is a demo:</strong> change or delete these posts under /ghost.')],
  ];
  let n = 0;
  for (const [i, [title, tags, excerpt, html]] of posts.entries()) {
    const r = await ask('POST', '/posts/?source=html', { headers, body: { posts: [{ title, tags: tags.map((name) => ({ name })), custom_excerpt: excerpt, html, status: 'published', featured: i === 0, published_at: new Date(Date.now() - (i + 1) * 86400000 * 3).toISOString() }] } });
    if (r.status === 201) n++; else say(`example post "${title}": ${r.status} ${r.error?.message ?? ''} ${r.error?.context ?? ''}`);
  }
  say(`${n} example posts`);
};
