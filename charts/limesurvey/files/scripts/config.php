<?php
// LimeSurvey's config.php, from the chart. Mounted over application/config/config.php.
if (!defined('BASEPATH')) { exit('No direct script access allowed'); }

return (static function (): array {
    $site = json_decode(file_get_contents('/config/site.json'), true);
    $https = str_starts_with(getenv('CHART_URL'), 'https://');
    $pg = getenv('CHART_DB_TYPE') === 'postgresql';
    $components = [
        'db' => [
            'connectionString' => ($pg ? 'pgsql' : 'mysql') . ':host=' . getenv('CHART_DB_HOST') . ';port=' . getenv('CHART_DB_PORT') . ';dbname=' . getenv('CHART_DB_NAME') . ';',
            'emulatePrepare' => true,
            'username' => getenv('CHART_DB_USER'),
            'password' => rtrim(file_get_contents('/secrets/db-password'), "\r\n"),
            'charset' => $pg ? 'utf8' : 'utf8mb4',
            'tablePrefix' => getenv('CHART_DB_PREFIX'),
        ],
        'urlManager' => ['urlFormat' => 'path', 'rules' => [], 'showScriptName' => false],
        'request' => ['csrfCookie' => ['secure' => $https, 'httpOnly' => true, 'sameSite' => 'Lax']],
    ];
    if (PHP_SAPI !== 'cli') {   // sessions in the database: every pod knows them
        $components['session'] = [
            'class' => 'application.core.web.DbHttpSession',
            'connectionID' => 'db',
            'sessionTableName' => '{{sessions}}',
            'autoCreateSessionTable' => false,   // the table exists; true would clean it up on every request
            'cookieParams' => ['secure' => $https, 'httponly' => true, 'samesite' => 'Lax'],
        ];
    }
    return [
        'components' => $components,
        'config' => array_merge([
            'debug' => 0,
            'debugsql' => 0,
            'mysqlEngine' => 'InnoDB',
        ], $site['config'], [
            'updatable' => false,   // updates come with a new image
            'configdir' => '/var/limesurvey/config',   // encryption keys, on the data volume
            'publicurl' => getenv('CHART_URL'),
            'allowedHosts' => array_merge([parse_url(getenv('CHART_URL'), PHP_URL_HOST)], $site['extraHosts']),
        ]),
    ];
})();
