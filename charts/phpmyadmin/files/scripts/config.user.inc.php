<?php
// phpMyAdmin's settings from the chart's values. The image's own config.inc.php reads this file at its end.
require_once '/scripts/lib.php';
$chart = chart_settings(); $ca = chart_ca();

// nginx counts the tries to sign in per visitor (SIGN_IN). phpMyAdmin takes a name and a password on every page, so those that nginx did not count are refused.
if (isset($_POST['pma_username']) && ($_SERVER['SIGN_IN'] ?? '') !== '1') { http_response_code(400); exit("Sign in on the start page.\n"); }

$cfg['Servers'] = [];
foreach ($chart['servers'] as $n => $s) {
    $x = ['verbose' => $s['name'], 'host' => $s['host'], 'port' => (string) $s['port'], 'auth_type' => 'cookie', 'compress' => false, 'AllowNoPassword' => false, 'AllowRoot' => $chart['allowRoot']];
    if ($s['sslMode'] !== 'disable') { $x += ['ssl' => true, 'ssl_verify' => $s['sslMode'] === 'verify-full', 'ssl_ca' => $ca]; }
    if ($s['databases']) { $x['only_db'] = str_replace('_', '\_', $s['databases']); }
    if ($store = $chart['store']) {
        $x += ['controlhost' => $store['host'], 'controlport' => (string) $store['port'], 'controluser' => $store['user'], 'controlpass' => rtrim((string) file_get_contents('/secrets/db-password'), "\r\n"), 'pmadb' => $store['name'],
            'control_ssl' => $store['tls'], 'control_ssl_verify' => true, 'control_ssl_ca' => $store['tls'] ? $ca : null];
        foreach (['bookmarktable' => 'bookmark', 'relation', 'table_info', 'table_coords', 'pdf_pages', 'column_info', 'history', 'table_uiprefs', 'tracking', 'userconfig', 'recent', 'favorite', 'users', 'usergroups', 'navigationhiding',
            'savedsearches', 'central_columns', 'designer_settings', 'export_templates'] as $k => $t) { $x[is_string($k) ? $k : $t] = chart_prefix($s['name']) . $t; }
    }
    $cfg['Servers'][$n + 1] = $x;
}
$cfg['PmaNoRelation_DisableWarning'] = !$chart['store'];
$cfg['AllowArbitraryServer'] = $chart['anyServerPattern'] !== '';
// The pattern is for the name; phpMyAdmin compares name and port together where one is typed.
$cfg['ArbitraryServerRegexp'] = $chart['anyServerPattern'] === '' ? '' : '~' . str_replace('~', '\~', $chart['anyServerPattern']) . '~';
if ($chart['url']) { $cfg['PmaAbsoluteUri'] = $chart['url'] . '/'; }

// Who signs in, from where, and who is refused: in the log of the pod.
$cfg['AuthLog'] = 'php'; $cfg['AuthLogSuccess'] = true;
$cfg['SendErrorReports'] = 'never'; $cfg['VersionCheck'] = false;
$cfg['DefaultLang'] = $chart['language'];
$cfg['ExecTimeLimit'] = $chart['timeout'];
$cfg['LoginCookieValidity'] = $chart['sessionMinutes'] * 60;
ini_set('session.gc_maxlifetime', (string) ($chart['sessionMinutes'] * 60 + 60));
if ($c = $chart['cache']) {
    $pw = is_readable('/secrets/cache-password') ? rtrim((string) file_get_contents('/secrets/cache-password'), "\r\n") : '';
    ini_set('session.save_handler', 'redis');
    ini_set('session.save_path', "tcp://{$c['host']}:{$c['port']}?timeout=5&read_timeout=5&prefix=" . rawurlencode($c['prefix']) . ($pw === '' ? '' : '&auth=' . rawurlencode($pw)));
}
foreach ($chart['config'] as $k => $v) { $cfg[$k] = $v; }
