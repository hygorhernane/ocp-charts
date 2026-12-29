<?php
// helm test: the sign-in page answers through the Service, the database is current, cron ran, no default passwords.
require __DIR__ . '/lib.php';
$bad = 0;
$check = function (string $what, bool $ok, string $more = '') use (&$bad) { say(($ok ? 'ok    ' : 'FAILED ') . $what . ($more ? " ($more)" : '')); $bad += $ok ? 0 : 1; };
$url = parse_url(getenv('CHART_URL'));
$port = $url['port'] ?? ($url['scheme'] === 'https' ? 443 : 80);
$get = function (string $path) use ($url, $port): array {
    $c = curl_init(getenv('TEST_URL') . $path);
    curl_setopt_array($c, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 60, CURLOPT_HTTPHEADER => [
        'Host: ' . $url['host'] . (isset($url['port']) ? ":$port" : ''), "X-Forwarded-Proto: {$url['scheme']}", "X-Forwarded-Port: $port"]]);
    $body = (string) curl_exec($c);
    return [curl_getinfo($c, CURLINFO_RESPONSE_CODE), $body];
};
[$code, $body] = $get('/');
$check('sign-in page', $code === 200 && str_contains($body, 'type="password"'), "HTTP $code");
[$code] = $get('/install/install.php');
$check('web installer is closed', $code === 403, "HTTP $code");
$check('database is current', site_state(quiet: false) === CURRENT);
require __DIR__ . '/boot.php';
$left = User::checkDefaultPasswords();
$check('no default passwords', !$left, implode(', ', $left));
if (getenv('TEST_CRON') === 'true') {
    $ok = false;
    for ($i = 0; $i < 60 && !$ok; $i++) {
        $i && sleep(5);
        $r = $DB->doQuery("SELECT COUNT(*) FROM glpi_crontasks WHERE mode = 2 AND lastrun > NOW() - INTERVAL 10 MINUTE")->fetch_row();
        $ok = (int) $r[0] > 0;
    }
    $check('scheduled tasks ran in the last 10 minutes', $ok);
}
exit($bad ? 1 : 0);
