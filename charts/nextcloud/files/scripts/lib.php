<?php
// Shared helpers. The image has no shell, so child processes start directly (proc_open with an array).
const CODE = '/var/www/html', DATA = '/var/nextcloud', CONFIG_FILE = DATA . '/config/config.php';
const CURRENT = 0, EMPTY_DB = 10, OUTDATED = 11, LOST_DB = 13, NEWER = 14, HALF = 15;

// RUNNING exists while the setup Job installs or upgrades; the other pods wait for it, and running ones answer 503
// (prepend.php). VERSION holds the version of the code the site was last set up for. INSTALLING exists from the first
// table until the install is complete, and names the database. KEYS lists the settings the chart gave last time.
const RUNNING = DATA . '/.chart-setup-running', VERSION = DATA . '/.chart-version';
const INSTALLING = DATA . '/.chart-installing', KEYS = DATA . '/.chart-keys';
const CRON_LOCK = DATA . '/.chart-cron.lock';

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

function occ(string ...$args): int { return run([PHP_BINARY, 'occ', '--no-interaction', '--no-ansi', ...$args]); }

function occ_text(string ...$args): ?string {   // what the command prints, null when it fails
    $p = proc_open([PHP_BINARY, 'occ', '--no-interaction', '--no-ansi', ...$args], [['file', '/dev/null', 'r'], ['pipe', 'w'], ['file', '/dev/null', 'w']], $pipes, CODE);
    if (!$p) { return null; }
    $out = stream_get_contents($pipes[1]);
    fclose($pipes[1]);
    return proc_close($p) === 0 ? rtrim($out, "\n") : null;
}

function secret(string $name): string {
    $f = "/secrets/$name";
    return is_readable($f) ? rtrim(file_get_contents($f), "\r\n") : '';
}

function code_version(): string {   // four numbers, for example 35.0.4.3
    static $v = null;
    if ($v === null) { require CODE . '/version.php'; $v = implode('.', $OC_Version); }
    return $v;
}

function can_upgrade_from(string $version): bool {
    require CODE . '/version.php';
    return isset($OC_VersionCanBeUpgradedFrom['nextcloud'][implode('.', array_slice(explode('.', $version), 0, 2))]);
}

function read_config(string $file = CONFIG_FILE): array {
    $CONFIG = [];
    if (function_exists('opcache_invalidate')) { @opcache_invalidate($file, true); }   // others write it too
    if (is_file($file)) { include $file; }
    return is_array($CONFIG) ? $CONFIG : [];
}

function db_name(): string { return getenv('CHART_DB_HOST') . '/' . getenv('CHART_DB_NAME'); }

function db(): PDO {
    $pg = getenv('CHART_DB_TYPE') === 'postgresql';
    return new PDO(($pg ? 'pgsql' : 'mysql') . ':host=' . getenv('CHART_DB_HOST') . ';port=' . getenv('CHART_DB_PORT') . ';dbname=' . getenv('CHART_DB_NAME'),
        getenv('CHART_DB_USER'), secret('db-password'), [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 5]);
}

function tables(PDO $db): array {   // Nextcloud's tables
    $schema = getenv('CHART_DB_TYPE') === 'postgresql' ? 'current_schema()' : 'DATABASE()';
    $all = $db->query("SELECT table_name FROM information_schema.tables WHERE table_schema = $schema AND table_type = 'BASE TABLE'")->fetchAll(PDO::FETCH_COLUMN);
    return array_values(array_filter($all, fn($t) => str_starts_with($t, getenv('CHART_DB_PREFIX'))));
}

// 0 installed, same version as the code; 10 nothing installed; 11 upgrade pending; 13 installed, but the database is
// empty; 14 the site is newer than the code; 15 tables, but no complete install; 1 the database does not answer yet.
function site_state(bool $quiet = true): int {
    try {
        $tables = tables(db());
    } catch (PDOException $e) {
        if (!$quiet) { say('database: ' . $e->getMessage()); }
        return 1;
    }
    $c = read_config();
    if (empty($c['installed'])) { return $tables ? HALF : EMPTY_DB; }
    if (!$tables) { return LOST_DB; }
    return [-1 => OUTDATED, 0 => CURRENT, 1 => NEWER][version_compare($c['version'] ?? '0', code_version())];
}
