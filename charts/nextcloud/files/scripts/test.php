<?php
// helm test: pages answer through the Service, private files do not, the site is current and background jobs run.
require __DIR__ . '/lib.php';
$bad = 0;
$check = function (string $what, bool $ok, string $more = '') use (&$bad) { say(($ok ? 'ok    ' : 'FAILED ') . $what . ($more !== '' ? " ($more)" : '')); $bad += $ok ? 0 : 1; };
$url = parse_url(getenv('CHART_URL'));
$port = $url['port'] ?? ($url['scheme'] === 'https' ? 443 : 80);
$get = function (string $path) use ($url, $port): array {
    $c = curl_init(getenv('TEST_URL') . $path);
    curl_setopt_array($c, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 60, CURLOPT_COOKIEFILE => '', CURLOPT_HTTPHEADER => [
        'Host: ' . $url['host'] . (isset($url['port']) ? ":$port" : ''), "X-Forwarded-Proto: {$url['scheme']}", "X-Forwarded-Port: $port"]]);
    $body = (string) curl_exec($c);
    return [curl_getinfo($c, CURLINFO_RESPONSE_CODE), $body, (string) curl_getinfo($c, CURLINFO_REDIRECT_URL)];
};
[$code, $body] = $get('/status.php');
$s = json_decode($body, true) ?: [];
$check('status', $code === 200 && ($s['installed'] ?? false) && !($s['maintenance'] ?? true) && !($s['needsDbUpgrade'] ?? true), "HTTP $code, " . ($s['versionstring'] ?? '?'));
[$code, $body] = $get('/login');
$check('sign-in page', $code === 200 && str_contains($body, 'data-requesttoken'), "HTTP $code");
if (preg_match('#src="(/[^"]+\.m?js)[?"]#', $body, $m)) {
    [$code] = $get($m[1]);
    $check('page assets', $code === 200, "HTTP $code");
} else { $check('page assets', false, 'none in the sign-in page'); }
[$code] = $get('/remote.php/dav/files/');
$check('WebDAV asks for a password', $code === 401, "HTTP $code");
[$code, , $to] = $get('/.well-known/caldav');
$check('calendar address', $code === 301 && str_ends_with($to, '/remote.php/dav/'), "HTTP $code");
foreach (['/config/config.php', '/data/.ncdata', '/occ', '/lib/base.php', '/.htaccess', '/version.php~', '/custom_apps/x/index.php'] as $path) {
    [$code] = $get($path);
    $check("closed: $path", in_array($code, [403, 404], true), "HTTP $code");
}
$check('site is current', site_state(quiet: false) === CURRENT);
if (getenv('CRON_INTERVAL')) {
    // From the database: occ refuses to run here when an administrator starts the test, as the pod then gets another user ID.
    // Any job that ran counts, not the end of a whole run: Nextcloud waits up to 3 minutes inside the first one, on purpose.
    $sql = 'SELECT MAX(last_run) FROM ' . getenv('CHART_DB_PREFIX') . 'jobs';
    while (!($last = (int) db()->query($sql)->fetchColumn()) && time() < $_SERVER['REQUEST_TIME'] + 180) { sleep(3); }
    $check('background jobs run', $last > time() - 3 * (int) getenv('CRON_INTERVAL') - 900, $last ? 'last one ' . (time() - $last) . ' s ago' : 'none yet');
}
exit($bad ? 1 : 0);
