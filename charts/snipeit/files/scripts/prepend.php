<?php
// Runs before every PHP script (auto_prepend_file). Only code that fits the database may work with it: not during the
// setup Job, and not from pods that still run the version before an update.
if (PHP_SAPI !== 'cli' && (is_file('/var/snipeit/.chart-setup-running')
        || !in_array(@file_get_contents('/tmp/chart-version'), @file('/var/snipeit/.chart-versions', FILE_IGNORE_NEW_LINES) ?: [], true))) {
    http_response_code(503);
    header('Retry-After: 30');
    header('Cache-Control: no-store');
    exit('<!DOCTYPE html><html lang="en"><meta charset="utf-8"><meta http-equiv="refresh" content="15"><title>Maintenance</title>'
        . '<body style="font:1.1rem system-ui,sans-serif;margin:15vh auto;max-width:32rem;padding:0 1rem"><h1>This site is being updated</h1>'
        . '<p>It will be back in a few minutes. This page reloads by itself.</p></body></html>');
}
