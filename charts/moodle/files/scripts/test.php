<?php
// helm test: the login page answers through the Service, the database is current, cron ran recently.
require __DIR__ . '/lib.php';
$bad = 0;
$check = function (string $what, bool $ok, string $more = '') use (&$bad) { say(($ok ? 'ok    ' : 'FAILED ') . $what . ($more ? " ($more)" : '')); $bad += $ok ? 0 : 1; };
$url = parse_url(getenv('MOODLE_URL'));
$https = $url['scheme'] === 'https';
$port = $url['port'] ?? ($https ? 443 : 80);
$c = curl_init(getenv('TEST_URL') . ($url['path'] ?? '') . '/login/index.php');
curl_setopt_array($c, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 60, CURLOPT_HTTPHEADER => [
    'Host: ' . $url['host'] . (isset($url['port']) ? ":$port" : ''), "X-Forwarded-Proto: {$url['scheme']}", "X-Forwarded-Port: $port"]]);
$body = (string) curl_exec($c);
$code = curl_getinfo($c, CURLINFO_RESPONSE_CODE);
$check('login page', $code === 200 && str_contains($body, 'logintoken'), "HTTP $code");
$check('database is current', site_state(quiet: false) === CURRENT);
if (getenv('TEST_CRON') === 'true') {
    $ok = false;
    for ($i = 0; $i < 60 && !$ok; $i++) { $i && sleep(5); $ok = run([PHP_BINARY, __DIR__ . '/cronage.php'], true) === 0; }
    $check('cron ran in the last 10 minutes', $ok);
}
exit($bad ? 1 : 0);
