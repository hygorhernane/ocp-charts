<?php
// Apply glpi.settings and glpi.smtp.
require __DIR__ . '/boot.php';
$site = json_decode(file_get_contents('/config/site.json'), true);
$new = [];
foreach ($site['settings'] as $key => $value) {
    [$context, $name] = str_contains($key, '/') ? explode('/', $key, 2) : ['core', $key];
    $new[$context][$name] = is_bool($value) ? (int) $value : $value;
}
$file = '/secrets/smtp-password';
if (is_readable($file)) { $new['core']['smtp_passwd'] = rtrim(file_get_contents($file), "\r\n"); }
foreach ($new as $context => $values) {
    $old = Config::getConfigurationValues($context, array_keys($values));
    $values = array_filter($values, fn($v, $k) => $k === 'smtp_passwd' || !array_key_exists($k, $old) || (string) $old[$k] !== (string) $v, ARRAY_FILTER_USE_BOTH);
    if ($values) { Config::setConfigurationValues($context, $values); echo "set $context: " . implode(', ', array_keys($values)) . "\n"; }
}
