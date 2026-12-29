<?php
// Run all of GLPI's due tasks every CRON_INTERVAL seconds: its own limit of 5 per run delays mail when many are due. On stop, the current run may finish first.
require __DIR__ . '/lib.php';
on_stop();
$every = max(10, (int) (getenv('CRON_INTERVAL') ?: 60));
while (!$stopping) {
    $start = time();
    touch('/tmp/cron-alive');
    clearstatcache();
    if (is_file(RUNNING) || !is_file(GLPI . '/version/' . @file_get_contents(VERSION))) { say('the setup Job is working: no tasks now'); }
    elseif (($rc = php('front/cron.php', '50')) !== 0) { say("cron run ended with code $rc"); }
    touch('/tmp/cron-alive');
    while (!$stopping && time() - $start < $every) { sleep(1); }
}
