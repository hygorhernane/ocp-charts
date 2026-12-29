<?php
// Init step of the web and cron pods: wait until the setup Job has installed or upgraded the site.
require __DIR__ . '/lib.php';
on_stop();
$last = null;
while (!$stopping) {
    $s = site_state();
    clearstatcache();
    if ($s === CURRENT && (is_file(RUNNING) || !is_file(CONFIG . '/config_db.php'))) { $s = 1; }   // the setup Job is not done
    if ($s === CURRENT) { say('the site is ready'); exit(0); }
    if ($s === NEWER_DB) { say('the database belongs to a newer GLPI than this image'); exit(1); }
    if ($s !== $last) { say(match ($s) { EMPTY_DB, HALF => 'waiting for the install', OUTDATED => 'waiting for the upgrade', default => 'waiting for the setup Job or the database' }); $last = $s; }
    sleep(3);
}
exit(143);
