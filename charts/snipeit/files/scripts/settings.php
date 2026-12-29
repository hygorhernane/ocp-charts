<?php
// The settings from the chart (snipeit.settings), written only where they differ.
chdir('/var/www/html');
require 'vendor/autoload.php';
$app = require 'bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
$want = json_decode(file_get_contents('/config/site.json'), true)['settings'];
$s = App\Models\Setting::first();
foreach ($want as $k => $v) {
    if (!array_key_exists($k, $s->getAttributes())) { fwrite(STDERR, "snipeit.settings: Snipe-IT has no setting named $k\n"); exit(1); }
    $v = is_bool($v) ? (int) $v : $v;
    if ((string) $s->getAttributes()[$k] !== (string) $v) { $s->$k = $v; fwrite(STDERR, "setting $k changed\n"); }
}
if ($s->isDirty()) { $s->saveQuietly(); Illuminate\Support\Facades\Cache::flush(); }
