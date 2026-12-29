<?php
// Shared helpers. The image has no shell, so child processes start directly (proc_open with an array).
const CODE = '/var/www/html', DATA = '/var/limesurvey', KEYS = DATA . '/config/security.php';
const CURRENT = 0, EMPTY_DB = 10, OUTDATED = 11, NEWER_DB = 14, HALF = 15, BROKEN = 16;

// RUNNING exists while the setup Job installs or updates; the other pods wait for it, and running ones answer 503
// (prepend.php). DBVERSION holds the database version the site was last set up for, VERSION the LimeSurvey version.
// INSTALLING exists from the first table until the install is complete, and names the database.
const RUNNING = DATA . '/.chart-setup-running', INSTALLING = DATA . '/.chart-installing';
const DBVERSION = DATA . '/.chart-dbversion', VERSION = DATA . '/.chart-version';

$stopping = false;

function say(string $m): void { fwrite(STDERR, gmdate('H:i:s') . " $m\n"); }

function on_stop(): void {
    pcntl_async_signals(true);
    foreach ([SIGTERM, SIGINT, SIGQUIT] as $s) {   // the image's stop signal is SIGQUIT (PHP-FPM)
        pcntl_signal($s, function () { $GLOBALS['stopping'] = true; });
    }
}

function run(array $cmd): int {
    $p = proc_open($cmd, [['file', '/dev/null', 'r'], STDERR, STDERR], $pipes, CODE);
    if (!$p) { return 127; }
    while (($s = proc_get_status($p))['running']) { usleep(200000); }
    proc_close($p);
    return $s['signaled'] ? 128 + $s['termsig'] : $s['exitcode'];
}

function console(string ...$args): int { return run([PHP_BINARY, 'application/commands/console.php', ...$args]); }

function secret(string $name): string {
    $f = "/secrets/$name";
    return is_readable($f) ? rtrim(file_get_contents($f), "\r\n") : '';
}

function code_version(string $key): string {   // versionnumber or dbversionnumber, from the code
    preg_match("/config\\['$key'\\]\\s*=\\s*['\"]?([^'\";]+)/", file_get_contents(CODE . '/application/config/version.php'), $m);
    return trim($m[1] ?? '');
}

function db_name(): string { return getenv('CHART_DB_HOST') . '/' . getenv('CHART_DB_NAME'); }

function db(): PDO {
    $pg = getenv('CHART_DB_TYPE') === 'postgresql';
    return new PDO(($pg ? 'pgsql' : 'mysql') . ':host=' . getenv('CHART_DB_HOST') . ';port=' . getenv('CHART_DB_PORT') . ';dbname=' . getenv('CHART_DB_NAME'),
        getenv('CHART_DB_USER'), secret('db-password'), [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 5]);
}

function tables(PDO $db): array {   // LimeSurvey's tables
    $schema = getenv('CHART_DB_TYPE') === 'postgresql' ? 'current_schema()' : 'DATABASE()';
    $all = $db->query("SELECT table_name FROM information_schema.tables WHERE table_schema = $schema AND table_type = 'BASE TABLE'")->fetchAll(PDO::FETCH_COLUMN);
    return array_values(array_filter($all, fn($t) => str_starts_with($t, getenv('CHART_DB_PREFIX'))));
}

// 0 installed and up to date, 10 no LimeSurvey tables, 11 update pending, 14 database newer than the code,
// 15 half-finished install, 16 an update stopped half way, 1 the database does not answer yet.
function site_state(bool $quiet = true): int {
    $p = getenv('CHART_DB_PREFIX');
    try {
        $db = db();
        $t = tables($db);
        if (!$t) { return EMPTY_DB; }
        if (!in_array("{$p}settings_global", $t, true) || !in_array("{$p}users", $t, true) || !in_array("{$p}permissions", $t, true)) { return HALF; }
        $s = $db->query("SELECT stg_name, stg_value FROM {$p}settings_global WHERE stg_name IN ('DBVersion', 'DBUpdateIncomplete')")->fetchAll(PDO::FETCH_KEY_PAIR);
        $admins = (int) $db->query("SELECT COUNT(*) FROM {$p}permissions WHERE permission = 'superadmin'")->fetchColumn();
    } catch (PDOException $e) {
        if (!$quiet) { say('database: ' . $e->getMessage()); }
        return 1;
    }
    if (empty($s['DBVersion']) || !$admins) { return HALF; }
    if (isset($s['DBUpdateIncomplete'])) { return BROKEN; }
    return [-1 => OUTDATED, 0 => CURRENT, 1 => NEWER_DB][(int) $s['DBVersion'] <=> (int) code_version('dbversionnumber')];
}
