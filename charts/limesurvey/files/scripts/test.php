<?php
// helm test: pages answer through the Service, private files do not, the database is current.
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
[$code] = $get('/');
$check('public page', $code === 200, "HTTP $code");
[$code, $body] = $get('/admin/authentication/sa/login');
$check('sign-in page', $code === 200 && str_contains($body, 'type="password"'), "HTTP $code");
if (preg_match('#(?:href|src)="[^"]*(/tmp/assets/[^"?]+\.(?:css|js))#', $body, $m)) {
    [$code] = $get($m[1]);
    $check('page assets', $code === 200, "HTTP $code");
} else { $check('page assets', false, 'none in the sign-in page'); }
foreach (['/installer/create-database.php', '/application/config/config.php', '/tmp/runtime/application.log', '/upload/surveys/1/files/fu_test'] as $path) {
    [$code] = $get($path);
    $check("closed: $path", in_array($code, [403, 404], true), "HTTP $code");
}
$check('database is current', site_state(quiet: false) === CURRENT);
$check('encryption keys are on the data volume', is_file(KEYS));
exit($bad ? 1 : 0);
