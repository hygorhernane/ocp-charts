<?php
// Read by wp-config.php (WORDPRESS_CONFIG_EXTRA). The chart's values that WordPress needs at every visit.
$chart = json_decode(file_get_contents('/config/site.json'), true);
define('AUTOMATIC_UPDATER_DISABLED', true); define('DISALLOW_FILE_EDIT', true);
define('DISALLOW_FILE_MODS', !$chart['doors']['fileMods'] && PHP_SAPI !== 'cli');
define('FORCE_SSL_ADMIN', str_starts_with((string) getenv('WORDPRESS_URL'), 'https:')); define('WP_MEMORY_LIMIT', ini_get('memory_limit'));
define('WP_DEBUG_DISPLAY', false);
if (getenv('DB_TLS') === 'true') { define('MYSQL_CLIENT_FLAGS', MYSQLI_CLIENT_SSL | MYSQLI_CLIENT_SSL_VERIFY_SERVER_CERT); }      // without the second flag PHP accepts every certificate
// The rules below are a plugin that nobody can switch off: it comes from the chart, not from the volume.
define('WPMU_PLUGIN_DIR', '/chart-plugins');
