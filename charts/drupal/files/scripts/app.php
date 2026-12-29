<?php
// What is special to Drupal.
const NAME = 'Drupal', DATA = '/var/drupal', PUBLIC_DIR = CODE . '/web', NOT_PUBLIC = [];

function code_version(): string {
    preg_match("/const VERSION = '([^']+)'/", file_get_contents(CODE . '/web/core/lib/Drupal.php'), $m);
    return $m[1];
}

function drush(string ...$args): int { return run([PHP_BINARY, CODE . '/vendor/drush/drush/drush.php', '--no-interaction', '--no-ansi', ...$args]); }

function app_installed(PDO $db, array $tables): bool {   // the installer's last step writes "done"
    if (!in_array('key_value', $tables, true) || !in_array('users_field_data', $tables, true)) { return false; }
    $v = $db->query("SELECT value FROM key_value WHERE collection = 'state' AND name = 'install_task'")->fetchColumn();
    return (is_resource($v) ? stream_get_contents($v) : $v) === 's:4:"done";';
}

function app_install(array $site): void {
    foreach (['ADMIN_PASSWORD_FILE' => '/secrets/admin-password', 'SITE_NAME' => $site['siteName'], 'SITE_MAIL' => $site['siteMail'],
              'ADMIN_USER' => $site['adminUser'], 'ADMIN_MAIL' => $site['adminEmail'], 'LANGCODE' => $site['language'],
              'RECIPE' => $site['recipe'], 'PROFILE' => $site['profile']] as $k => $v) { putenv("DRUPAL_$k=$v"); }
    if (($rc = run([PHP_BINARY, '/usr/local/bin/drupal-install'])) !== 0) { fail("install failed ($rc)"); }
    foreach ($site['extraRecipes'] as $r) { if (($rc = drush('recipe', $r)) !== 0) { fail("recipe $r failed ($rc)"); } }
    // Drupal's "standard" profile opens with a welcome page that only administrators may see: visitors would get "access denied"
    if (drush('php:eval', '$c = \Drupal::configFactory()->getEditable("system.site"); if ($c->get("page.front") === "/admin/welcome") { $c->set("page.front", "/user/login")->save(); }') !== 0) { fail('front page failed'); }
    if ($site['theme'] !== '' && (drush('theme:install', $site['theme']) !== 0 || drush('config:set', 'system.theme', 'default', $site['theme']) !== 0)) { fail("theme {$site['theme']} failed"); }
}

function app_pending(): bool {   // database updates of the new code; also when Drush cannot tell
    $rc = run([PHP_BINARY, CODE . '/vendor/drush/drush/drush.php', '--no-interaction', 'updatedb:status', '--format=json'], $out);
    return $rc !== 0 || !in_array(trim($out), ['', '[]', '{}'], true);
}

function app_update(): void {
    if (($rc = drush('updatedb')) !== 0) { fail("update failed ($rc); the site stays closed. See the lines above, restore the backup if needed, and run the update again"); }
}

function app_settings(array $site, bool $first): void {   // the caches belong to one version of the code
    if (!$first && !in_array(code_version(), versions(), true) && ($rc = drush('cache:rebuild')) !== 0) { fail("clearing the caches failed ($rc)"); }
    if (($rc = drush('php:script', 'config', '--script-path=/scripts')) !== 0) { fail("configuration failed ($rc)"); }
}

function app_cron(): void { if (($rc = drush('--quiet', 'cron')) !== 0) { say("cron ended with code $rc"); } }

function app_test(callable $get, callable $check): void {
    [$code, $body] = $get('/');
    $check('public page', $code === 200 && str_contains($body, 'Drupal'), "HTTP $code");
    [$code, $body] = $get('/user/login');
    $check('sign-in page', $code === 200 && str_contains($body, 'type="password"'), "HTTP $code");
    preg_match('#href="(/[^"]+\.css[^"]*)"#', $body, $m);
    [$code] = $get(html_entity_decode($m[1] ?? '/none'));
    $check('page assets', $code === 200, "HTTP $code " . ($m[1] ?? ''));
    foreach (['/core/install.php', '/core/rebuild.php', '/update.php', '/sites/default/settings.php', '/core/core.services.yml', '/autoload.php'] as $path) {
        [$code, $body] = $get($path);
        $check("closed: $path", in_array($code, [403, 404], true), "HTTP $code");
    }
}
