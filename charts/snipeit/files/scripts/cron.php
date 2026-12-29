<?php
// Run the application's background tasks every CRON_INTERVAL seconds. On stop, the current run may finish first.
require __DIR__ . '/lib.php';
on_stop();
$every = max(10, (int) (getenv('CRON_INTERVAL') ?: 60));
while (!$stopping) {
    $start = time();
    touch('/tmp/cron-alive');
    if (closed()) { say('the setup Job is working: no tasks now'); }
    else { app_cron(); }
    touch('/tmp/cron-alive');
    while (!$stopping && time() - $start < $every) { sleep(1); }
}
