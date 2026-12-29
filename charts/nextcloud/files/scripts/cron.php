<?php
// Run Nextcloud's background jobs every CRON_INTERVAL seconds. On stop, the current run may finish first.
require __DIR__ . '/lib.php';
on_stop();
$every = max(60, (int) (getenv('CRON_INTERVAL') ?: 300));
$lock = fopen(CRON_LOCK, 'c') ?: exit(1);
while (!$stopping) {
    $start = time();
    touch('/tmp/cron-alive');
    clearstatcache();
    $ran = false;
    if (flock($lock, LOCK_SH | LOCK_NB)) {   // the setup Job holds it during an upgrade
        if (!is_file(RUNNING) && @file_get_contents(VERSION) === code_version()) {
            $rc = run([PHP_BINARY, '-f', CODE . '/cron.php']);
            $ran = true;
            if ($rc !== 0) { say("background jobs ended with code $rc"); }
        }
        flock($lock, LOCK_UN);
    }
    touch('/tmp/cron-alive');
    $next = $ran ? $every : 5;   // the setup Job is just ending: try again soon, not after a whole interval
    while (!$stopping && time() - $start < $next) { sleep(1); }
}
