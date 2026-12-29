<?php
// Shared helpers. The image has no shell, so child processes start directly (proc_open with an array).
const GLPI = '/var/www/html';
const CURRENT = 0, EMPTY_DB = 10, OUTDATED = 11, NEWER_DB = 14, HALF = 15;

// RUNNING exists while the setup Job installs, upgrades or changes plugins; the other pods wait for it, and running
// ones answer 503 (prepend.php). VERSION holds the GLPI version the database was last set up for.
// INSTALLING exists from the first table until the default accounts are secured.
define('DATA', '/var/glpi');
define('CONFIG', getenv('GLPI_CONFIG_DIR') ?: DATA . '/config');
const RUNNING = DATA . '/.chart-setup-running', INSTALLING = DATA . '/.chart-installing', VERSION = DATA . '/.chart-version';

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
    $p = proc_open($cmd, [['file', '/dev/null', 'r'], $quiet ? $null : STDERR, $quiet ? $null : STDERR], $pipes, GLPI);
    if (!$p) { return 127; }
    while (($s = proc_get_status($p))['running']) { usleep(200000); }
    proc_close($p);
    return $s['signaled'] ? 128 + $s['termsig'] : $s['exitcode'];
}

function php(string ...$args): int { return run(array_merge([PHP_BINARY], $args)); }

function console(string ...$args): int { return php('bin/console', ...$args, ...['--no-interaction', '--no-ansi']); }

function secret(string $name): string {
    $f = "/secrets/$name";
    return is_readable($f) ? rtrim(file_get_contents($f), "\r\n") : '';
}

function db(): mysqli {
    mysqli_report(MYSQLI_REPORT_ERROR | MYSQLI_REPORT_STRICT);
    $db = mysqli_init();
    $db->options(MYSQLI_OPT_CONNECT_TIMEOUT, 5);
    $db->real_connect(getenv('CHART_DB_HOST'), getenv('CHART_DB_USER'), secret('db-password'), getenv('CHART_DB_NAME'), (int) getenv('CHART_DB_PORT'));
    return $db;
}

// 0 installed and up to date, 10 no GLPI tables, 11 upgrade pending, 14 database newer than the code,
// 15 half-finished install, 1 the database does not answer yet.
function site_state(bool $quiet = true): int {
    static $code = null;
    if ($code === null) {
        $code = ['version' => trim(basename(glob(GLPI . '/version/*')[0]))];
        $code['dbversion'] = $code['version'] . '@' . sha1_file(GLPI . '/install/mysql/glpi-empty.sql');
    }
    try {
        $db = db();
        $n = (int) $db->query("SELECT COUNT(*) FROM information_schema.tables WHERE table_schema = DATABASE() AND table_name LIKE 'glpi\\_%'")->fetch_row()[0];
        if ($n === 0) { return EMPTY_DB; }
        $has = $db->query("SHOW TABLES LIKE 'glpi\\_configs'")->num_rows;
        $rows = $has ? array_column($db->query("SELECT name, value FROM glpi_configs WHERE context = 'core' AND name IN ('version', 'dbversion')")->fetch_all(), 1, 0) : [];
        $db->close();
    } catch (mysqli_sql_exception $e) {
        if (!$quiet) { say('database: ' . $e->getMessage()); }
        return 1;
    }
    if (empty($rows['version'])) { return HALF; }
    if (($rows['dbversion'] ?? '') === $code['dbversion']) { return CURRENT; }
    return version_compare($rows['version'], $code['version'], '>') ? NEWER_DB : OUTDATED;
}
