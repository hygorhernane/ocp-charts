<?php
// Runs before every PHP script (auto_prepend_file).
if (PHP_SAPI !== 'cli') {
    // Only code that matches the database may work with it: not during the setup Job, and not from pods that still run the
    // version before or after an upgrade. Nextcloud's apps know this answer as maintenance mode, and try again later.
    if (is_file('/var/nextcloud/.chart-setup-running')
            || @file_get_contents('/var/nextcloud/.chart-version') !== @file_get_contents('/tmp/chart-version')) {
        $path = $_SERVER['SCRIPT_NAME'] ?? '';
        header('Cache-Control: no-store');
        if ($path === '/status.php') {
            $v = (string) @file_get_contents('/tmp/chart-version');
            header('Content-Type: application/json');
            exit(json_encode(['installed' => true, 'maintenance' => true, 'needsDbUpgrade' => false, 'version' => $v,
                'versionstring' => implode('.', array_slice(explode('.', $v), 0, 3)), 'edition' => '', 'productname' => 'Nextcloud', 'extendedSupport' => false]));
        }
        http_response_code(503);
        header('Retry-After: 60');
        header('X-Nextcloud-Maintenance-Mode: 1');
        if (in_array($path, ['/remote.php', '/public.php'], true)) {
            header('Content-Type: application/xml; charset=utf-8');
            exit('<?xml version="1.0" encoding="utf-8"?>' . "\n" . '<d:error xmlns:d="DAV:" xmlns:s="http://sabredav.org/ns"><s:exception>Sabre\DAV\Exception\ServiceUnavailable</s:exception><s:message>System in maintenance mode.</s:message></d:error>');
        }
        exit('<!DOCTYPE html><html lang="en"><meta charset="utf-8"><meta http-equiv="refresh" content="15"><title>Maintenance</title>'
            . '<body style="font:1.1rem system-ui,sans-serif;margin:15vh auto;max-width:32rem;padding:0 1rem"><h1>This site is being updated</h1>'
            . '<p>It will be back in a few minutes. This page reloads by itself.</p></body></html>');
    }
    // Sign-in sessions in Valkey/Redis: every pod knows them.
    if (getenv('CHART_CACHE_HOST')) {
        $p = is_readable('/secrets/cache-password') ? rtrim(file_get_contents('/secrets/cache-password'), "\r\n") : '';
        ini_set('session.save_handler', 'redis');
        ini_set('session.save_path', 'tcp://' . getenv('CHART_CACHE_HOST') . ':' . getenv('CHART_CACHE_PORT') . '?prefix=PHPSESSION:' . getenv('CHART_DB_NAME') . ':' . ($p === '' ? '' : '&auth=' . rawurlencode($p)));
        unset($p);
    }
}
