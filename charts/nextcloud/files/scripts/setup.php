<?php
// Install on an empty database, upgrade when the code is newer, then the settings and apps from the chart.
require __DIR__ . '/lib.php';
on_stop();
$site = json_decode(file_get_contents('/config/site.json'), true);
$code = code_version();

$lock = fopen(DATA . '/.chart-setup.lock', 'c');   // a Job of an earlier helm upgrade may still work
if (!flock($lock, LOCK_EX | LOCK_NB)) { say('waiting for another setup Job'); flock($lock, LOCK_EX) || exit(1); }

for ($i = 0; ($s = site_state(quiet: $i % 10 !== 9)) === 1; $i++) {   // show the error now and then
    if ($stopping) { exit(143); }
    if ($i === 0) { say('waiting for the database'); }
    sleep(3);
}
$c = read_config();
$from = $c['version'] ?? '';
$ours = is_file(INSTALLING) && file_get_contents(INSTALLING) === db_name();   // an install of this chart, in this database
if ($s === NEWER) { say("the site has Nextcloud $from, newer than this image ($code); Nextcloud cannot go back"); exit(1); }
if ($s === LOST_DB) { say('config.php belongs to an installed site, but the database is empty. Restore the database, or use a new data volume for a new site'); exit(1); }
if ($s === HALF && !$ours) { say('the database has Nextcloud tables, but config.php of that site is not on the data volume. Restore the volume, or empty the database for a new site'); exit(1); }
if ($s === OUTDATED && !can_upgrade_from($from)) { say("Nextcloud $code cannot upgrade a site with $from: upgrade one major version at a time"); exit(1); }

if (getenv('CHART_DB_TYPE') === 'postgresql' && getenv('PGAPPNAME')) {   // sessions of a setup pod that was killed may still hold locks
    db()->query("SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE usename = current_user AND pid <> pg_backend_pid() AND application_name = '" . getenv('PGAPPNAME') . "'");
}

// Nextcloud copies every setting it reads into config.php and never forgets one there, and lists only grow. Remove what
// the chart gave before and now gives differently, or no longer gives.
$given = read_config(DATA . '/config/container.config.php');
$old = json_decode(@file_get_contents(KEYS) ?: '[]', true);
if ($c && ($drop = array_values(array_filter(array_keys($c), fn($k) => array_key_exists($k, $given) ? $c[$k] !== $given[$k] : in_array($k, $old, true))))) {
    $f = fopen(CONFIG_FILE, 'r+');
    flock($f, LOCK_EX) || exit(1);
    $c = array_diff_key(read_config(), array_flip($drop));
    $text = "<?php\n\$CONFIG = " . var_export($c, true) . ";\n";
    ftruncate($f, 0);
    fwrite($f, $text) === strlen($text) || exit(1);
    fclose($f);
    say('changed settings: ' . implode(', ', $drop));
}
file_put_contents(KEYS, json_encode(array_keys($given))) || exit(1);

$upgrade = $s === OUTDATED || is_file(RUNNING) && $s === CURRENT && !$ours;
if ($s === CURRENT && !$upgrade) { $upgrade = (json_decode(occ_text('status', '--output=json') ?? '', true)['needsDbUpgrade'] ?? false) === true; }   // an app needs it
$new = $s === EMPTY_DB || $s === HALF || $ours;
if ($new) {
    if (secret('admin-password') === '') { say('admin-password is empty'); exit(1); }
    touch(RUNNING) || exit(1);
    if ($s !== CURRENT) {
        if ($s === HALF) {
            say('an earlier install stopped half way: installing again');
            $db = db();
            $pg = getenv('CHART_DB_TYPE') === 'postgresql';
            if (!$pg) { $db->exec('SET FOREIGN_KEY_CHECKS = 0'); }
            foreach (tables($db) as $t) { $db->exec('DROP TABLE ' . ($pg ? "\"$t\" CASCADE" : "`$t`")); }
            $db = null;
        } else {
            say("installing Nextcloud $code");
        }
        if (is_file(CONFIG_FILE)) { unlink(CONFIG_FILE); }   // without a complete install it holds nothing worth keeping
        file_put_contents(INSTALLING, db_name()) || exit(1);
        touch(DATA . '/config/CAN_INSTALL') || exit(1);
        $rc = occ('maintenance:install', '--database=' . $given['dbtype'], '--database-host=' . getenv('CHART_DB_HOST'), '--database-port=' . getenv('CHART_DB_PORT'),
            '--database-name=' . getenv('CHART_DB_NAME'), '--database-user=' . getenv('CHART_DB_USER'), '--database-pass=' . secret('db-password'),
            '--admin-user=' . $site['adminUser'], '--admin-pass=' . secret('admin-password'),
            ...($site['adminEmail'] !== '' ? ['--admin-email=' . $site['adminEmail']] : []), ...['--data-dir=' . DATA . '/data']);
        if ($rc !== 0) { say("install failed ($rc)"); exit(1); }
    }
    occ('background:cron') === 0 || exit(1);
} elseif ($upgrade) {
    $cron = fopen(CRON_LOCK, 'c');   // scheduled jobs of the old version may finish first
    for ($i = 0; !flock($cron, LOCK_EX | LOCK_NB) && $i < 150; $i++) {
        if ($stopping) { exit(143); }
        if ($i === 0) { say('waiting for running background jobs'); }
        sleep(1);
    }
    // Maintenance mode the administrator had switched on stays on. A repeated attempt reads it from the marker.
    $keep = is_file(RUNNING) ? trim(file_get_contents(RUNNING)) === 'keep' : !empty($c['maintenance']);
    file_put_contents(RUNNING, $keep ? "keep\n" : "off\n") || exit(1);
    say("upgrading from $from to $code; the site is closed until it is done");
    sleep(5);   // requests that are being served may finish
    if (!empty(read_config()['maintenance'])) { occ('maintenance:mode', '--off') === 0 || exit(1); }
    $rc = occ('upgrade');
    if ($rc !== 0) { say("upgrade failed ($rc); the site stays closed"); exit(1); }
    occ('maintenance:mode', $keep ? '--on' : '--off') === 0 || exit(1);
    if ($keep) { say('maintenance mode was on before the upgrade and stays on'); }
}
if (($now = site_state(quiet: false)) !== CURRENT) { say("the site is still not up to date (state $now)"); exit(1); }
(file_put_contents(VERSION . '.new', $code) && rename(VERSION . '.new', VERSION)) || exit(1);
foreach ([INSTALLING, RUNNING] as $f) { if (is_file($f)) { unlink($f); } }
if ($new || $upgrade) { say('the site is open'); }

// From here on the site is open. A failure ends this Job with an error, but closes nothing.
if ($new || $upgrade) {
    foreach (['db:add-missing-columns', 'db:add-missing-indices', 'db:add-missing-primary-keys'] as $cmd) { occ($cmd) === 0 || exit(1); }
    if ($new) { occ('maintenance:repair', '--include-expensive') === 0 || exit(1); }   // quick while the site is empty
}
$failed = [];
$apps = json_decode(occ_text('app:list', '--output=json') ?? '', true) ?: exit(1);
foreach ($site['apps'] as $app) {
    if (isset($apps['enabled'][$app])) { continue; }
    if (occ(array_key_exists($app, $apps['disabled']) ? 'app:enable' : 'app:install', $app) !== 0) { $failed[] = $app; }
}
foreach ($site['appsDisabled'] as $app) {
    if (isset($apps['enabled'][$app]) && occ('app:disable', $app) !== 0) { $failed[] = $app; }
}
foreach ($site['settings'] as $name => $value) {
    [$app, $key] = explode('/', $name, 2);
    $value = is_bool($value) ? ($value ? 'true' : 'false') : (string) $value;
    if (occ_text('config:app:get', $app, $key) === $value) { continue; }
    if (occ('config:app:set', $app, $key, "--value=$value") !== 0) { $failed[] = $name; }
}
if (($office = $site['collabora']) && !in_array('richdocuments', $failed, true)) {
    // The app keeps a copy of what Collabora can do, and editing works only with it. Collabora may still be starting.
    for ($i = 0; ($r = @file_get_contents($office['url'] . '/hosting/discovery', false, stream_context_create(['http' => ['timeout' => 5]]))) === false && $i < 60; $i++) {
        if ($stopping) { exit(143); }
        if ($i === 0) { say('waiting for Collabora'); }
        sleep(5);
    }
    if ($r === false || occ('richdocuments:activate-config', '--wopi-url=' . $office['url'], '--callback-url=' . $office['callback']) !== 0) { $failed[] = 'collabora'; }
}
if ($failed) { say('not applied: ' . implode(', ', $failed)); exit(1); }
say('done');
