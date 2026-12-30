<?php
// WordPress's background tasks: publishing planned posts, checks, clean-up. One run after the other, for ever.
require __DIR__ . '/lib.php';
// The stop signal of the image is SIGQUIT (PHP-FPM).
$stop = false; pcntl_async_signals(true); foreach ([SIGTERM, SIGINT, SIGQUIT] as $s) { pcntl_signal($s, function () use (&$stop) { $stop = true; }); }
while (!$stop) {
    [$ok, $t] = wp(['cron', 'event', 'run', '--due-now', '--quiet'], null, true);
    if ($ok) { touch('/tmp/alive'); } if (trim($t) !== '') { say(substr($t, 0, 600)); }
    for ($i = 0; $i < (int) getenv('CRON_INTERVAL') && !$stop; $i++) { sleep(1); }
}
