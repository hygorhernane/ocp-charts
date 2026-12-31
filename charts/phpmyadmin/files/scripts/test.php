<?php
// helm test: does the page answer, are the doors closed, do the servers in the list answer? With the demo it also signs in and reads the example shop.
require __DIR__ . '/lib.php';
$chart = chart_settings(); $bad = 0; $jar = []; $check = function (bool $ok, string $what) use (&$bad) { echo $ok ? 'ok ' : 'FAILED ', $what, "\n"; $bad |= !$ok; return $ok; };
$scheme = parse_url($chart['url'] ?: 'http://x', PHP_URL_SCHEME); $host = parse_url($chart['url'], PHP_URL_HOST) ?: 'phpmyadmin';
$get = function (string $path, ?array $form = null) use (&$jar, $scheme, $host, $chart) {
    $c = curl_init(getenv('SERVICE_URL') . $path); $to = '';
    $h = ["Host: $host", "X-Forwarded-Proto: $scheme"]; if ($chart['allowedNetworks']) { $h[] = 'X-Forwarded-For: ' . explode('/', $chart['allowedNetworks'][0])[0]; }
    curl_setopt_array($c, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 60, CURLOPT_HTTPHEADER => $h, CURLOPT_COOKIE => implode('; ', array_map(fn($k, $v) => "$k=$v", array_keys($jar), $jar)),
        CURLOPT_HEADERFUNCTION => function ($c, $l) use (&$to, &$jar) { if (preg_match('/^set-cookie: ([^=]+)=([^;]*)/i', $l, $m)) { $jar[$m[1]] = $m[2]; } if (stripos($l, 'location:') === 0) { $to = trim(substr($l, 9)); } return strlen($l); }]);
    if ($form !== null) { curl_setopt_array($c, [CURLOPT_POST => true, CURLOPT_POSTFIELDS => http_build_query($form)]); }
    $b = (string) curl_exec($c); return [curl_getinfo($c, CURLINFO_RESPONSE_CODE), $b, $to];
};
$login = function (string $user, string $pw, int $server = 1, string $route = '/') use (&$jar, $get) {
    $jar = []; [, $p] = $get('/'); preg_match('/name="token" value="([^"]+)"/', $p, $t); preg_match('/name="set_session" value="([^"]+)"/', $p, $s);
    return $get("/index.php?route=$route", ['pma_username' => $user, 'pma_password' => $pw, 'server' => $server, 'token' => html_entity_decode($t[1] ?? ''), 'set_session' => $s[1] ?? '']);
};
$said = fn(string $page) => preg_match('/<div[^>]*class="alert alert-(danger|warning)".*?<\/div>/s', preg_replace('/<noscript>.*?<\/noscript>|<div[^>]*id="js-https-mismatch".*?<\/div>/s', '', $page), $m) ? trim(substr(preg_replace('/\s+/', ' ', html_entity_decode(strip_tags($m[0]))), 0, 160)) : 'no message';
[$code, $page] = $get('/'); $check($code === 200 && str_contains($page, 'id="login_form"'), "the sign-in page answers ($code)");
[, $page] = $get('/index.php?route=/server/databases'); $check(!str_contains($page, 'information_schema'), 'strangers see no databases');
$closed = ['/config.inc.php', '/composer.json', '/ChangeLog', '/RELEASE-DATE-' . getenv('VERSION'), '/setup/', '/vendor/autoload.php', '/libraries/config.default.php', '/sql/create_tables.sql', '/show_config_errors.php', '/.rtlcssrc.json'];
$open = array_filter($closed, fn($p) => $get($p)[0] !== 404); $check(!$open, 'closed: ' . implode(' ', $open ?: $closed));
[$code] = $login('somebody', 'x', 1, '/server/databases'); $check($code === 400, "a sign-in that goes around the limit is refused ($code)");
if (!$chart['allowRoot']) { [$code, $page] = $login('root', 'wrong'); $check($code !== 302 && str_contains($page, 'Access denied!'), "root is not let in ($code)"); }
foreach ($chart['servers'] as $s) {
    $f = @fsockopen($s['host'], $s['port'], $n, $e, 10); $x = $f ? (string) fread($f, 200) : ''; $check(strlen($x) > 5, "server \"{$s['name']}\" " . ($f ? 'answers' . (ord($x[4] ?? "\0") === 255 ? ', but refuses: ' . substr($x, 7, 100) : '') : "does not answer: $e"));
}
if (is_readable('/demo/db-password')) {
    [$code, $page] = $login('shop', 'wrong'); $check($code !== 302, 'a wrong password is refused: ' . $said($page));
    [$code, $page, $to] = $login('shop', trim((string) file_get_contents('/demo/db-password')));
    if ($check($code === 302, "the demo's user signs in ($code" . ($code === 302 ? ')' : '): ' . $said($page)))) {
        [$code, $page] = $get('/index.php?route=/sql&server=1&db=shop&table=revenue_per_month&pos=0'); $check($code === 200 && str_contains($page, '2026-01'), "and reads the example shop ($code)");
        if ($chart['store']) { [$code, $page] = $get('/index.php?route=/check-relations&server=1'); $check($code === 200 && substr_count($page, 'text-success') > 15 && !str_contains($page, 'text-danger'), "queries and settings can be saved ($code, " . substr_count($page, 'text-success') . ' features on)'); }
    }
}
exit($bad);
