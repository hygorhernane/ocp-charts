<?php
// Install on an empty database, upgrade when the code is newer, then apply the settings from the chart.
require __DIR__ . '/lib.php';
on_stop();
$site = json_decode(file_get_contents('/config/site.json'), true);
$marker = (getenv('MOODLE_DATA_DIR') ?: '/var/moodledata') . '/.chart-maintenance';

for ($i = 0; ; $i++) {
    $s = site_state(quiet: $i % 10 !== 9);   // show the error now and then
    if (in_array($s, [CURRENT, EMPTY_DB, OUTDATED, NEWER_DB, 15], true)) { break; }
    if ($stopping) { exit(143); }
    if ($i === 0) { say('waiting for the database'); }
    sleep(3);
}

if ($s === NEWER_DB) { say('the database belongs to a newer Moodle than this image; Moodle cannot go back'); exit(1); }
if ($s === 15) { say('an earlier install stopped half way; empty the database and start again'); exit(1); }

if ($s !== CURRENT) { touch(RUNNING) || exit(1); }
if ($s === EMPTY_DB) {
    say('installing');
    $rc = php('admin/cli/install_database.php', '--agree-license', "--lang={$site['language']}",
        "--adminuser={$site['adminUser']}", '--adminpass=' . secret('admin-password'), "--adminemail={$site['adminEmail']}",
        "--fullname={$site['fullName']}", "--shortname={$site['shortName']}");
    if ($rc !== 0) { say("install failed ($rc)"); exit(1); }
}
if ($s === OUTDATED) {
    say('upgrading, with the site in maintenance mode');
    if (!is_file(dirname($marker) . '/climaintenance.html')) {
        php('admin/cli/maintenance.php', '--enable') === 0 || exit(1);
        touch($marker);
    }
    $rc = php('admin/cli/upgrade.php', '--non-interactive');
    if ($rc !== 0) { say("upgrade failed ($rc); the site stays in maintenance mode"); exit(1); }
}
if (site_state(quiet: false) !== CURRENT) { say('the site is still not up to date'); exit(1); }
$rc = php(__DIR__ . '/settings.php');
if ($rc !== 0) { say("settings failed ($rc)"); exit(1); }
if (is_file(RUNNING)) {
    php('admin/cli/purge_caches.php') === 0 || exit(1);
    unlink(RUNNING);
}
if (is_file($marker)) {   // only when this Job switched it on
    php('admin/cli/maintenance.php', '--disable') === 0 || exit(1);
    unlink($marker);
}
say('done');
