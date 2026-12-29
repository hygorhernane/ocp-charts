<?php
// Shared helpers. The image has no shell, so child processes start directly (proc_open with an array).
const MOODLE = '/var/www/html';
const CURRENT = 0, EMPTY_DB = 10, OUTDATED = 11, NEWER_DB = 14;

// Exists while the setup Job works. The other pods wait for it: Moodle looks complete before the installer has saved
// its last settings, and a pod that starts then would cache a half-finished configuration.
define('RUNNING', (getenv('MOODLE_DATA_DIR') ?: '/var/moodledata') . '/.chart-setup-running');

$stopping = false;

function say(string $m): void { fwrite(STDERR, gmdate('H:i:s') . " $m\n"); }

function on_stop(): void {
    pcntl_async_signals(true);
    foreach ([SIGTERM, SIGINT, SIGQUIT] as $s) {   // the image's stop signal is SIGQUIT (PHP-FPM)
        pcntl_signal($s, function () { $GLOBALS['stopping'] = true; });
    }
}

function run(array $cmd, bool $quiet = false): int {
    $null = ['file', '/dev/null', 'w'];
    $p = proc_open($cmd, [['file', '/dev/null', 'r'], $quiet ? $null : STDERR, $quiet ? $null : STDERR], $pipes, MOODLE);
    if (!$p) { return 127; }
    while (($s = proc_get_status($p))['running']) { usleep(200000); }
    proc_close($p);
    return $s['signaled'] ? 128 + $s['termsig'] : $s['exitcode'];
}

function php(string ...$args): int { return run(array_merge([PHP_BINARY], $args)); }

function site_state(bool $quiet = true): int { return run([PHP_BINARY, __DIR__ . '/state.php'], $quiet); }

function secret(string $name): string {
    $f = "/secrets/$name";
    return is_readable($f) ? rtrim(file_get_contents($f), "\r\n") : '';
}
