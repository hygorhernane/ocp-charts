<?php
// Init step of the web and cron pods: wait until the setup Job has installed or upgraded the site.
require __DIR__ . '/lib.php';
on_stop();
file_put_contents('/tmp/chart-version', code_version()) || exit(1);   // for prepend.php and cron.php
$last = null;
while (!$stopping) {
    $s = site_state();
    clearstatcache();
    if ($s === CURRENT && (is_file(RUNNING) || @file_get_contents(VERSION) !== code_version())) { $s = 1; }   // the setup Job is not done
    if ($s === CURRENT) { say('the site is ready'); exit(0); }
    if ($s === NEWER) { say('the site has a newer Nextcloud than this image'); exit(1); }
    if ($s !== $last) {
        say(match ($s) { EMPTY_DB, HALF => 'waiting for the install', OUTDATED => 'waiting for the upgrade',
            LOST_DB => 'the database is empty: see the log of the setup Job', default => 'waiting for the setup Job or the database' });
        $last = $s;
    }
    sleep(3);
}
exit(143);
