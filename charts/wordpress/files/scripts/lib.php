<?php
// Shared by the chart's scripts.
const DATA = '/var/wordpress', DONE = DATA . '/.chart-setup';
function say(string $s): void { fwrite(STDERR, "chart: $s\n"); }
function fail(string $s): never { say("FAILED: $s"); exit(1); }
$site = json_decode(file_get_contents('/config/site.json'), true, 32, JSON_THROW_ON_ERROR);
/** Runs WP-CLI. Returns [worked, text]. Secrets go through $stdin, never through the arguments. */
function wp(array $args, ?string $stdin = null, bool $plugins = false): array {
    $cmd = ['/usr/local/bin/wp', ...($plugins ? [] : ['--skip-plugins', '--skip-themes']), ...$args];
    $p = proc_open($cmd, [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['file', '/tmp/wp-err', 'w']], $io) ?: fail('cannot start WP-CLI');
    if ($stdin !== null) { fwrite($io[0], $stdin); } fclose($io[0]);
    $out = trim(stream_get_contents($io[1])); fclose($io[1]); $ok = proc_close($p) === 0;
    return [$ok, $ok ? $out : trim($out . "\n" . file_get_contents('/tmp/wp-err'))];
}
/** Runs WP-CLI and stops with its message if it fails. */
function must(array $args, ?string $stdin = null, bool $plugins = false): string {
    [$ok, $text] = wp($args, $stdin, $plugins); if (!$ok) { fail(implode(' ', array_slice($args, 0, 3)) . ': ' . substr($text, 0, 800)); } return $text;
}
/** What the web pods wait for: this setup, with this version of WordPress and these values, has finished. */
function mark(): string { return (string) getenv('SETUP_ID'); }
