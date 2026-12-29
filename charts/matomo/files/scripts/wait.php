<?php
// Init step of the other pods: wait until the setup Job has installed or updated the site.
require __DIR__ . '/lib.php';
on_stop();
put('/tmp/chart-version', code_version());   // for prepend.php
$told = false;
while (!$stopping) {
    if (!closed()) { say('the site is ready'); exit(0); }
    if (!is_file(RUNNING) && ($v = versions()) && version_compare(code_version(), newest($v), '<')) {
        fail('the database belongs to ' . NAME . ' ' . newest($v) . ', newer than this image');
    }
    if (!$told) { say('waiting for the setup Job'); $told = true; }
    sleep(3);
}
exit(143);
