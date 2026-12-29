<?php
// Init step of the web pods: wait until the setup Job has installed or updated the site.
require __DIR__ . '/lib.php';
on_stop();
file_put_contents('/tmp/chart-dbversion', code_version('dbversionnumber')) || exit(1);   // for prepend.php
$last = null;
while (!$stopping) {
    $s = site_state();
    clearstatcache();
    if ($s === CURRENT && (is_file(RUNNING) || !is_file(DBVERSION) || !is_file(KEYS))) { $s = 1; }   // the setup Job is not done
    if ($s === CURRENT) { say('the site is ready'); exit(0); }
    if ($s === NEWER_DB) { say('the database belongs to a newer LimeSurvey than this image'); exit(1); }
    if ($s !== $last) {
        say(match ($s) { EMPTY_DB, HALF => 'waiting for the install', OUTDATED => 'waiting for the update',
            BROKEN => 'an update stopped half way: see the log of the setup Job', default => 'waiting for the setup Job or the database' });
        $last = $s;
    }
    sleep(3);
}
exit(143);
