<?php
// Nextcloud settings from the chart (NEXTCLOUD_EXTRA_CONFIG). They win over config.php and over the image's settings.
return (static function (): array {
    $read = static fn (string $name): string => is_readable("/secrets/$name") ? rtrim(file_get_contents("/secrets/$name"), "\r\n") : '';
    $site = json_decode(file_get_contents('/config/site.json'), true);
    $c = $site['config'];
    $c['dbpassword'] = $read('db-password');
    if (isset($c['redis'])) { $c['redis']['password'] = $read('cache-password'); }
    if (!empty($c['mail_smtpauth'])) { $c['mail_smtppassword'] = $read('smtp-password'); }
    // Collabora signs the address it calls, which is the Service with http. Nextcloud must check it against that one.
    if ($site['collabora'] && ($_SERVER['HTTP_HOST'] ?? '') === substr($site['collabora']['callback'], 7)) { $c['overwriteprotocol'] = 'http'; }
    return $c;
})();
