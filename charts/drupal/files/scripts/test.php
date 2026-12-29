<?php
// helm test: pages answer through the Service, private files do not, the site is installed and up to date.
require __DIR__ . '/lib.php';
$bad = 0;
$check = function (string $what, bool $ok, string $more = '') use (&$bad) { say(($ok ? 'ok    ' : 'FAILED ') . $what . ($more ? " ($more)" : '')); $bad += $ok ? 0 : 1; };
$url = parse_url(getenv('CHART_URL'));
$port = $url['port'] ?? ($url['scheme'] === 'https' ? 443 : 80);
$get = function (string $path) use ($url, $port): array {
    $c = curl_init(getenv('TEST_URL') . $path);
    curl_setopt_array($c, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 60, CURLOPT_COOKIEFILE => '', CURLOPT_HTTPHEADER => [
        'Host: ' . $url['host'] . (isset($url['port']) ? ":$port" : ''), "X-Forwarded-Proto: {$url['scheme']}", "X-Forwarded-Port: $port"]]);
    $body = (string) curl_exec($c);
    return [curl_getinfo($c, CURLINFO_RESPONSE_CODE), $body];
};
app_test($get, $check);
$check('the site is installed', site_state(quiet: false) === INSTALLED);
$check('the database fits this version', !closed(), code_version());
exit($bad ? 1 : 0);
