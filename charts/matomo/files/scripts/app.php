<?php
// What is special to Matomo.
const NAME = 'Matomo', DATA = '/var/matomo', PUBLIC_DIR = CODE, NOT_PUBLIC = ['config', 'core', 'lang', 'tmp', 'vendor', 'tests'];

function code_version(): string {
    preg_match("/const VERSION = '([^']+)'/", file_get_contents(CODE . '/core/Version.php'), $m);
    return $m[1];
}

function matomo(string ...$args): int { return run([PHP_BINARY, '/scripts/matomo.php', ...$args]); }
function console(string ...$args): int { return run([PHP_BINARY, CODE . '/console', '--no-interaction', '--no-ansi', ...$args]); }

function app_installed(PDO $db, array $tables): bool {
    if (!in_array('matomo_option', $tables, true) || !in_array('matomo_user', $tables, true)) { return false; }
    return $db->query("SELECT COUNT(*) FROM matomo_option WHERE option_name = 'version_core'")->fetchColumn() > 0
        && $db->query('SELECT COUNT(*) FROM matomo_user WHERE superuser_access = 1')->fetchColumn() > 0;
}

function app_install(array $site): void { if (($rc = matomo('install')) !== 0) { fail("install failed ($rc)"); } }
function app_pending(): bool { return matomo('pending') !== 0; }

function app_update(): void {
    if (($rc = matomo('settings')) !== 0) { fail("settings failed ($rc)"); }
    if (($rc = console('core:update', '--yes')) !== 0 || matomo('pending') !== 0) { fail("update failed ($rc); the site stays closed. See the lines above, restore the backup if needed, and run the update again"); }
}

function app_settings(array $site, bool $first): void {
    if (!in_array(code_version(), versions(), true)) { console('cache:clear'); }   // made by another version
    if (($rc = matomo('settings')) !== 0) { fail("settings failed ($rc)"); }
}

function app_cron(): void {   // the reports are made by the web pods
    global $stopping;
    while (!$stopping && !@file_get_contents(getenv('CHART_SERVICE') . '/healthz', false, stream_context_create(['http' => ['timeout' => 5]]))) { sleep(3); }
    if ($stopping) { return; }
    if (($rc = console('core:archive', '--url=' . getenv('CHART_SERVICE') . '/')) !== 0) { say("making the reports ended with code $rc"); }
}

function app_test(callable $get, callable $check): void {
    [$code, $body] = $get('/');
    $check('sign-in page', $code === 200 && str_contains($body, 'type="password"'), "HTTP $code");
    preg_match('#href="(index\.php\?module=Proxy[^"]+)"#', $body, $m);
    [$code] = $get('/' . html_entity_decode($m[1] ?? 'none'));
    $check('page assets', $code === 200, "HTTP $code");
    [$code, $body] = $get('/matomo.js');
    $check('counting script', $code === 200 && str_contains($body, 'Matomo'), "HTTP $code");
    [$code] = $get('/matomo.php');
    $check('counting address', $code === 200, "HTTP $code");
    foreach (['/config/config.ini.php', '/config/global.ini.php', '/tmp/', '/console', '/core/Version.php', '/vendor/autoload.php', '/index.php?module=Installation&action=databaseSetup'] as $path) {
        [$code, $body] = $get($path);
        $check("closed: $path", in_array($code, [302, 403, 404], true) || !str_contains($body, 'type="text" name="host"') && str_contains($path, 'Installation'), "HTTP $code");
    }
}
