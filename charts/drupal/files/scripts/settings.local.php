<?php
// Included by settings.php. Your own file /var/drupal/settings.site.php on the data volume is read after it.
if (getenv('CHART_SMTP_HOST')) {
    $config['system.mail']['interface']['default'] = 'symfony_mailer';
    $config['system.mail']['mailer_dsn'] = [
        'scheme' => getenv('CHART_SMTP_SECURITY') === 'ssl' ? 'smtps' : 'smtp', 'host' => getenv('CHART_SMTP_HOST'), 'port' => (int) getenv('CHART_SMTP_PORT'),
        'user' => getenv('CHART_SMTP_USER') ?: null, 'password' => is_readable('/secrets/smtp-password') ? rtrim(file_get_contents('/secrets/smtp-password'), "\r\n") : null,
        'options' => ['starttls' => ['require_tls' => true], 'none' => ['auto_tls' => false]][getenv('CHART_SMTP_SECURITY')] ?? [],
    ];
}
if (is_file('/config/extra-settings.php')) { include '/config/extra-settings.php'; }
if (is_file('/var/drupal/settings.site.php')) { include '/var/drupal/settings.site.php'; }
