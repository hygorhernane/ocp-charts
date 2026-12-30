<?php
// Installs WordPress at the first run; later it updates the database and applies the values. Runs in a Job, before the web pods are ready.
require __DIR__ . '/lib.php';
$first = false;
for ($i = 0; ; $i++) {
    mysqli_report(MYSQLI_REPORT_OFF); $db = mysqli_init(); $db->options(MYSQLI_OPT_CONNECT_TIMEOUT, 5);
    if (getenv('DB_TLS') === 'true') { $db->ssl_set(null, null, ini_get('openssl.cafile') ?: null, null, null); }
    if (@$db->real_connect(getenv('WORDPRESS_DB_HOST_ONLY'), getenv('WORDPRESS_DB_USER'), trim(file_get_contents('/secrets/db-password')), getenv('WORDPRESS_DB_NAME'), (int) getenv('WORDPRESS_DB_PORT'), null, getenv('DB_TLS') === 'true' ? MYSQLI_CLIENT_SSL | MYSQLI_CLIENT_SSL_VERIFY_SERVER_CERT : 0)) { break; }
    if ($i % 10 === 0) { say('waiting for the database: ' . mysqli_connect_error()); }
    if ($i > 150) { fail('no database after five minutes'); } sleep(2);
}
if (!wp(['core', 'is-installed'])[0]) {
    $first = true; $a = $site['admin'];
    must(['core', 'install', '--url=' . getenv('WORDPRESS_URL'), '--title=' . $site['title'], '--admin_user=' . $a['username'], '--admin_email=' . $a['email'], '--skip-email', '--prompt=admin_password'], trim(file_get_contents('/secrets/admin-password')) . "\n");
    if ($site['language'] !== 'en_US') {
        [$ok, $t] = wp(['language', 'core', 'install', $site['language'], '--activate']);
        if (!$ok) { say("the language {$site['language']} could not be downloaded, the site stays in English: " . substr($t, 0, 200)); }
    }
    must(['option', 'update', 'timezone_string', $site['timezone']]); must(['option', 'update', 'permalink_structure', '/%year%/%monthnum%/%postname%/']);
    // The example post, page and comment of a new WordPress help nobody.
    if ($ids = must(['post', 'list', '--post_type=post,page', '--post_status=any', '--format=ids'])) { must(['post', 'delete', ...explode(' ', $ids), '--force']); }
    say('WordPress ' . must(['core', 'version']) . ' installed');
} else {
    say('WordPress ' . must(['core', 'version']) . ': ' . strtok(must(['core', 'update-db']), "\n"));
}
// The database decides here, so that nobody can open these doors by a click.
$o = $site['doors'];
foreach (['users_can_register' => $o['registration'] ? '1' : '0', 'default_role' => 'subscriber', 'default_comment_status' => $o['comments'] ? 'open' : 'closed', 'default_ping_status' => 'closed', 'default_pingback_flag' => '0'] as $k => $v) { must(['option', 'update', $k, $v]); }
foreach ($site['options'] as $k => $v) { must(['option', 'update', $k, '--format=' . (is_array($v) ? 'json' : 'plaintext'), is_array($v) ? json_encode($v) : (string) $v]); }
foreach (['plugin' => $site['plugins'], 'theme' => $site['themes']] as $kind => $list) {
    foreach ($list as $x) {
        [$name, $version] = str_starts_with($x, 'https://') ? [$x, ''] : array_pad(explode('@', $x, 2), 2, '');
        $have = str_starts_with($x, 'https://') ? '' : (wp([$kind, 'get', $name, '--field=version'])[1] ?? '');
        if (!preg_match('/^[0-9][^\s]*$/', $have)) { must([$kind, 'install', $name, ...($version ? ["--version=$version"] : [])], null, true); say("$kind $x installed"); }
        elseif ($version && $version !== $have) { must([$kind, 'install', $name, "--version=$version", '--force'], null, true); say("$kind $name: $have -> $version"); }
        if ($kind === 'plugin' && !str_starts_with($x, 'https://') && !wp(['plugin', 'is-active', $name], null, true)[0]) { must(['plugin', 'activate', $name], null, true); }
        elseif ($kind === 'plugin' && str_starts_with($x, 'https://')) { must(['plugin', 'install', $x, '--activate', '--force'], null, true); }
    }
}
if ($t = $site['activeTheme']) { must(['theme', 'activate', $t], null, true); }
if ($site['demo'] && !wp(['option', 'get', 'chart_demo'])[0]) { require __DIR__ . '/demo.php'; must(['option', 'add', 'chart_demo', 'done', '--autoload=no']); }
must(['rewrite', 'flush'], null, true); wp(['cache', 'flush'], null, true);
file_put_contents(DONE . '.new', mark()); rename(DONE . '.new', DONE); say('ready');
