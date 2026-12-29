<?php
// Run Moodle's scheduled tasks every CRON_INTERVAL seconds. On stop, the current run may finish first.
require __DIR__ . '/lib.php';
on_stop();
$every = max(10, (int) (getenv('CRON_INTERVAL') ?: 60));
while (!$stopping) {
    $start = time();
    touch('/tmp/cron-alive');
    $rc = php('admin/cli/cron.php', '--keep-alive=0');
    if ($rc !== 0) { say("cron run ended with code $rc"); }
    touch('/tmp/cron-alive');
    while (!$stopping && time() - $start < $every) { sleep(1); }
}
