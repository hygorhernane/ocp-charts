<?php
// helm test: does the site answer, are the doors closed, can the administrator sign in, do the background tasks run?
require __DIR__ . '/lib.php';
$bad = 0; $check = function (bool $ok, string $what) use (&$bad) { echo $ok ? 'ok ' : 'FAILED ', $what, "\n"; $bad |= !$ok; return $ok; };
$u = parse_url(getenv('WORDPRESS_URL')); $host = $u['host'] . (isset($u['port']) ? ":{$u['port']}" : ''); $jar = tempnam('/tmp', 'jar');
$get = function (string $path, ?array $form = null, bool $keep = false) use ($u, $host, $jar) {
    $c = curl_init(getenv('SERVICE_URL') . $path); $to = '';
    curl_setopt_array($c, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 60, CURLOPT_HTTPHEADER => ["Host: $host", "X-Forwarded-Proto: {$u['scheme']}", 'X-Forwarded-Port: ' . ($u['port'] ?? ($u['scheme'] === 'https' ? 443 : 80))], CURLOPT_HEADERFUNCTION => function ($c, $l) use (&$to, &$head) { $head .= $l; if (stripos($l, 'location:') === 0) { $to = trim(substr($l, 9)); } return strlen($l); }]);
    if ($form !== null) { curl_setopt_array($c, [CURLOPT_POST => true, CURLOPT_POSTFIELDS => http_build_query($form)]); }
    if ($keep) { curl_setopt($c, CURLOPT_COOKIE, @file_get_contents($jar) ?: ''); }
    $b = (string) curl_exec($c); if ($keep && preg_match_all('/^set-cookie: ([^=]+=[^;]+)/mi', (string) $head, $m)) { $all = array_filter(explode('; ', (string) @file_get_contents($jar))); foreach ($m[1] as $x) { $all[strtok($x, '=')] = $x; } $new = []; foreach ($all as $x) { $new[strtok($x, '=')] = $x; } file_put_contents($jar, implode('; ', $new)); }
    return [curl_getinfo($c, CURLINFO_RESPONSE_CODE), $b, $to];
};
[$code, $page] = $get('/'); $check($code === 200 && str_contains($page, htmlspecialchars($site['title'])), "the start page answers ($code) with the title");
$check(!preg_match('/name="generator" content="WordPress/', $page), 'the page does not tell the version of WordPress');
$d = $site['doors']; $closed = ['/wp-config.php', '/wp-admin/install.php', '/readme.html', '/.git/config', '/wp-content/plugins/index.php']; if (!$d['xmlrpc']) { $closed[] = '/xmlrpc.php'; }
$open = array_filter($closed, fn($p) => $get($p)[0] !== 404); $check(!$open, 'closed: ' . implode(' ', $open ?: $closed));
if (!$d['userListing']) { $check($get('/wp-json/wp/v2/users')[0] === 404 && !str_contains($get('/?author=1')[2], '/author/'), 'strangers cannot read the names of the authors'); }
if (!$d['registration']) { $check(str_contains($get('/wp-login.php?action=register')[2], 'registration=disabled'), 'strangers cannot make an account'); }
[$code, , $to] = $get('/wp-admin/'); $check($code === 302 && str_contains($to, 'wp-login.php'), "the administration asks for the sign-in ($code)");
$login = fn(string $name, string $pw) => $get('/wp-login.php', ['log' => $name, 'pwd' => $pw, 'wp-submit' => 'Log In', 'testcookie' => '1'], true);
file_put_contents($jar, 'wordpress_test_cookie=WP%20Cookie%20check'); [$code, $page] = $login('nobody', 'wrong'); $check($code === 200 && str_contains($page, 'login_error'), 'a stranger\'s password is refused');
file_put_contents($jar, 'wordpress_test_cookie=WP%20Cookie%20check'); [$code] = $login($site['admin']['username'], trim(file_get_contents('/secrets/admin-password')));
if ($check($code === 302, "the administrator signs in ($code; not after a change of the password in WordPress)")) {
    [$code, $page] = $get('/wp-admin/plugins.php', null, true); $check($code === 200 && str_contains($page, 'wp-admin-bar-my-account'), "and opens the administration ($code)");
    if (!$d['fileMods']) { [$code, $page] = $get('/wp-admin/plugin-install.php', null, true); $check($code === 403, "plugins cannot be installed on the web ($code" . ($code === 403 ? '' : ' ' . substr(preg_replace('/\s+/', ' ', strip_tags($page)), 0, 200)) . ')'); }
}
$late = array_filter(json_decode(must(['cron', 'event', 'list', '--format=json', '--fields=hook,time']), true) ?: [], fn($e) => $e['time'] < time() - 600); $check(!$late, 'the background tasks are on time' . ($late ? ': late are ' . implode(' ', array_column($late, 'hook')) : ''));
foreach ($site['plugins'] as $p) { $n = explode('@', $p)[0]; if (!str_starts_with($p, 'https://')) { $check(wp(['plugin', 'is-active', $n], null, true)[0], "plugin $n is on"); } }
if ($site['demo']) { [$c1, $p1] = $get('/news/'); preg_match('#/wp-content/uploads/[^"\s]+\.jpg#', $p1, $m); $check($c1 === 200 && $m && $get($m[0])[0] === 200, 'the example news are there, with pictures'); }
exit($bad);
