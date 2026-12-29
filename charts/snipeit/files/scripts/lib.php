<?php
// Shared helpers. The image has no shell, so child processes start directly (proc_open with an array).
// app.php holds what is special to this application.
const CODE = '/var/www/html';
require __DIR__ . '/app.php';
const INSTALLED = 0, NO_DB = 1, EMPTY_DB = 10, HALF = 15;

// RUNNING exists while the setup Job changes the database: other pods wait for it, and running ones answer 503
// (prepend.php). VERSIONS lists the versions of the code that may work with the database as it is now: the one that
// changed it last, and others that needed no change. INSTALLING exists from the first table until the install is
// complete, and names the database.
const RUNNING = DATA . '/.chart-setup-running', INSTALLING = DATA . '/.chart-installing', VERSIONS = DATA . '/.chart-versions';

$stopping = false;

function say(string $m): void { fwrite(STDERR, gmdate('H:i:s') . " $m\n"); }
function fail(string $m): never { say($m); exit(1); }

function on_stop(): void {
    pcntl_async_signals(true);
    foreach ([SIGTERM, SIGINT, SIGQUIT] as $s) {   // the image's stop signal is SIGQUIT (PHP-FPM)
        pcntl_signal($s, function () { $GLOBALS['stopping'] = true; });
    }
}

function run(array $cmd, ?string &$out = null): int {   // with $out: collect the standard output instead of showing it
    $keep = func_num_args() > 1;
    $p = proc_open($cmd, [['file', '/dev/null', 'r'], $keep ? ['pipe', 'w'] : STDERR, STDERR], $pipes, CODE);
    if (!$p) { return 127; }
    if ($keep) { $out = stream_get_contents($pipes[1]); }
    while (($s = proc_get_status($p))['running']) { usleep(100000); }
    proc_close($p);
    return $s['signaled'] ? 128 + $s['termsig'] : $s['exitcode'];
}

function secret(string $name): string {
    $f = "/secrets/$name";
    return is_readable($f) ? rtrim(file_get_contents($f), "\r\n") : '';
}

function put(string $file, string $text): void {
    (file_put_contents("$file.new", $text) !== false && rename("$file.new", $file)) || fail("cannot write $file");
}

function site(): array { return json_decode(file_get_contents('/config/site.json'), true, flags: JSON_THROW_ON_ERROR); }
function versions(): array { clearstatcache(); return is_file(VERSIONS) ? file(VERSIONS, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) : []; }
function newest(array $v): string { usort($v, 'version_compare'); return end($v) ?: '0'; }
function closed(): bool { clearstatcache(); return is_file(RUNNING) || !in_array(code_version(), versions(), true); }

function db_name(): string { return getenv('CHART_DB_HOST') . '/' . getenv('CHART_DB_NAME'); }

function db(): PDO {
    $pg = getenv('CHART_DB_TYPE') === 'postgresql';
    return new PDO(($pg ? 'pgsql' : 'mysql') . ':host=' . getenv('CHART_DB_HOST') . ';port=' . getenv('CHART_DB_PORT') . ';dbname=' . getenv('CHART_DB_NAME'),
        getenv('CHART_DB_USER'), secret('db-password'), [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 5]);
}

function tables(PDO $db): array {
    $schema = getenv('CHART_DB_TYPE') === 'postgresql' ? 'current_schema()' : 'DATABASE()';
    return $db->query("SELECT table_name FROM information_schema.tables WHERE table_schema = $schema AND table_type = 'BASE TABLE'")->fetchAll(PDO::FETCH_COLUMN);
}

function drop_tables(PDO $db): void {
    $pg = getenv('CHART_DB_TYPE') === 'postgresql';
    if (!$pg) { $db->exec('SET FOREIGN_KEY_CHECKS = 0'); }
    foreach (tables($db) as $t) { $db->exec('DROP TABLE ' . ($pg ? "\"$t\" CASCADE" : "`$t`")); }
}

// INSTALLED, NO_DB (does not answer yet), EMPTY_DB (no tables) or HALF (tables, but no complete site).
function site_state(bool $quiet = true): int {
    try {
        $db = db();
        $t = tables($db);
        return !$t ? EMPTY_DB : (app_installed($db, $t) ? INSTALLED : HALF);
    } catch (PDOException $e) {
        if (!$quiet) { say('database: ' . $e->getMessage()); }
        return NO_DB;
    }
}
