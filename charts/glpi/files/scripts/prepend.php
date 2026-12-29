<?php
// Runs before every PHP script (auto_prepend_file): settings that depend on Secrets.
(function () {
    // Only the version that matches the database may work with it: not during the setup Job, and not from pods that
    // still run the version before or after.
    $done = @file_get_contents('/var/glpi/.chart-version');
    if (PHP_SAPI !== 'cli' && (is_file('/var/glpi/.chart-setup-running') || ($done && !is_file("/var/www/html/version/$done")))) {
        http_response_code(503);
        header('Retry-After: 30');
        header('Cache-Control: no-store');
        exit('<!DOCTYPE html><html lang="en"><meta charset="utf-8"><meta http-equiv="refresh" content="15"><title>Maintenance</title>'
            . '<body style="font:1.1rem system-ui,sans-serif;margin:15vh auto;max-width:32rem;padding:0 1rem"><h1>GLPI is being updated</h1>'
            . '<p>It will be back in a few minutes. This page reloads by itself.</p></body></html>');
    }
    if ($host = getenv('CHART_CACHE_HOST')) {
        $password = is_readable('/secrets/cache-password') ? rtrim(file_get_contents('/secrets/cache-password'), "\r\n") : '';
        if (PHP_SAPI !== 'cli') {
            ini_set('session.save_handler', 'redis');
            ini_set('session.save_path', "tcp://$host:" . getenv('CHART_CACHE_PORT') . '?prefix=glpi-session:' . ($password === '' ? '' : '&auth=' . rawurlencode($password)));
        }
    }
})();
