<?php
// Apply moodle.settings, moodle.smtp and moodle.languages.
define('CLI_SCRIPT', true);
require '/var/www/html/config.php';
require __DIR__ . '/lib.php';
if (is_file(RUNNING)) {   // after an install or upgrade: give settings that have no value yet their default
    require_once $CFG->libdir . '/adminlib.php';
    purge_all_caches();
    \core\session\manager::set_user(get_admin());
    $n = count(admin_apply_default_settings(null, false));
    mtrace("default values saved: $n");
}
$site = json_decode(file_get_contents('/config/site.json'), true);
$settings = $site['settings'];
$file = '/secrets/smtp-password';
if (is_readable($file)) { $settings['smtppass'] = rtrim(file_get_contents($file), "\r\n"); }
foreach ($settings as $key => $value) {
    [$plugin, $name] = str_contains($key, '/') ? explode('/', $key, 2) : [null, $key];
    $value = is_bool($value) ? (int) $value : $value;
    if ((string) get_config($plugin ?? 'core', $name) !== (string) $value) {
        set_config($name, $value, $plugin);
        mtrace("set $key");
    }
}
$missing = array_diff($site['languages'], array_keys(get_string_manager()->get_list_of_translations(true)));
if ($missing) {
    $c = new \tool_langimport\controller();
    $c->install_languagepacks(array_values($missing));
    foreach (array_merge($c->info, $c->errors) as $m) { mtrace(strip_tags($m)); }
    if ($c->errors) { exit(1); }
}
