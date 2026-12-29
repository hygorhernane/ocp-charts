<?php
// GLPI's cache settings: Valkey/Redis when the chart has one, files on the data volume otherwise.
$host = getenv('CHART_CACHE_HOST');
if (!$host) { return []; }
$password = is_readable('/secrets/cache-password') ? rtrim(file_get_contents('/secrets/cache-password'), "\r\n") : '';
return ['contexts' => ['core' => [
    'dsn' => 'redis://' . ($password === '' ? '' : rawurlencode($password) . '@') . "$host:" . getenv('CHART_CACHE_PORT'),
    'options' => [],
]]];
