<?php
// Laravel's "schedule:run" starts every task through a shell, which this image does not have. This starts the tasks that
// are due directly. The weekly backup task is left out: it needs mysqldump. Back up with your database's own tools.
chdir('/var/www/html');
require 'vendor/autoload.php';
$app = require 'bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
$bad = 0;
foreach ($app->make(Illuminate\Console\Scheduling\Schedule::class)->dueEvents($app) as $e) {
    if (!preg_match("/artisan['\"]?\\s+(\\S+)\\s*(.*)$/", (string) $e->command, $m) || in_array($m[1], ['snipeit:backup', 'backup:clean'], true) || !$e->filtersPass($app)) { continue; }
    fwrite(STDERR, gmdate('H:i:s') . " task {$m[1]}\n");
    $p = proc_open([PHP_BINARY, 'artisan', $m[1], ...str_getcsv($m[2], ' ', "'", ''), '--no-interaction', '--no-ansi'], [['file', '/dev/null', 'r'], STDERR, STDERR], $pipes);
    if (($rc = proc_close($p)) !== 0) { fwrite(STDERR, "task {$m[1]} ended with code $rc\n"); $bad = 1; }
}
exit($bad);
