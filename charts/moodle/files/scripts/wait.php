<?php
// Init step of the web and cron pods: wait until the setup Job has installed or upgraded the site.
require __DIR__ . '/lib.php';
on_stop();
$last = null;
while (!$stopping) {
    $s = site_state();
    clearstatcache();
    if ($s === CURRENT && is_file(RUNNING)) { $s = 1; }   // installed, but the setup Job is not done
    if ($s === CURRENT) { say('the site is ready'); exit(0); }
    if ($s === NEWER_DB) { say('the database belongs to a newer Moodle than this image'); exit(1); }
    if ($s !== $last) { say(match ($s) { EMPTY_DB, 15 => 'waiting for the install', OUTDATED => 'waiting for the upgrade', 1 => 'waiting for the setup Job or the database', default => 'waiting' }); $last = $s; }
    sleep(3);
}
exit(143);
