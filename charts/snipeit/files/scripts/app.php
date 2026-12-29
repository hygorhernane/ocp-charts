<?php
// What is special to Snipe-IT.
const NAME = 'Snipe-IT', DATA = '/var/snipeit', PUBLIC_DIR = CODE . '/public', NOT_PUBLIC = [];

function code_version(): string { return ltrim((include CODE . '/config/version.php')['app_version'], 'v'); }

function artisan(string ...$args): int { return run([PHP_BINARY, CODE . '/artisan', '--no-interaction', '--no-ansi', ...$args]); }

function app_installed(PDO $db, array $tables): bool {   // Snipe-IT's own rule: there are users and settings
    if (!in_array('users', $tables, true) || !in_array('settings', $tables, true)) { return false; }
    return $db->query('SELECT COUNT(*) FROM users')->fetchColumn() > 0 && $db->query('SELECT COUNT(*) FROM settings')->fetchColumn() > 0;
}

function app_install(array $site): void {
    if (strlen(secret('admin-password')) < 10) { fail('admin-password needs 10 characters or more'); }
    foreach (['ADMIN_PASSWORD_FILE' => '/secrets/admin-password', 'SITE_NAME' => $site['siteName'], 'ADMIN_USERNAME' => $site['adminUser'],
              'ADMIN_FIRST_NAME' => $site['adminFirstName'], 'ADMIN_LAST_NAME' => $site['adminLastName'], 'ADMIN_EMAIL' => $site['adminEmail'],
              'LOCALE' => $site['language'], 'CURRENCY' => $site['currency']] as $k => $v) { putenv("SNIPEIT_$k=$v"); }
    if (($rc = run([PHP_BINARY, '/usr/local/bin/snipeit-install'])) !== 0) { fail("install failed ($rc)"); }
}

function app_pending(): bool { return artisan('migrate:status', '--pending=3') !== 0; }   // 3: there are new migrations

function app_update(): void {
    if (($rc = artisan('migrate', '--force')) !== 0) { fail("update failed ($rc); the site stays closed. See the lines above, restore the backup if needed, and run the update again"); }
}

function app_settings(array $site, bool $first): void {
    foreach (['private', 'public'] as $k) {   // signs the API tokens
        if (!is_file(DATA . "/storage/oauth-$k.key") && !$first) { fail(DATA . "/storage/oauth-$k.key is missing: restore it from your backup, or API tokens stop working"); }
    }
    if (!in_array(code_version(), versions(), true)) { artisan('view:clear'); artisan('cache:clear'); }   // made by another version
    if (($rc = run([PHP_BINARY, '/scripts/settings.php'])) !== 0) { fail("settings failed ($rc)"); }
}

function app_cron(): void { if (($rc = run([PHP_BINARY, '/scripts/schedule.php'])) !== 0) { say("scheduled tasks ended with code $rc"); } }

function app_test(callable $get, callable $check): void {
    [$code, $body] = $get('/login');
    $check('sign-in page', $code === 200 && str_contains($body, 'type="password"'), "HTTP $code");
    preg_match('#href="[^"]*?(/css/[^"]+\.css[^"]*)"#', $body, $m);
    [$code] = $get($m[1] ?? '/none');
    $check('page assets', $code === 200, "HTTP $code " . ($m[1] ?? ''));
    [$code] = $get('/');
    $check('closed without a sign-in', $code === 302, "HTTP $code");
    foreach (['/.env', '/uploads/x.php', '/web.config', '/storage/oauth-private.key', '/setup'] as $path) {
        [$code] = $get($path);
        $check("closed: $path", in_array($code, [302, 403, 404], true), "HTTP $code");
    }
    $check('API keys are on the data volume', is_file(DATA . '/storage/oauth-private.key'));
}
