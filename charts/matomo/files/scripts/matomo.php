<?php
// Matomo has no installer for the command line. This does what its web installer does, with the same functions.
//   install   tables, plugins, administrator, first website      pending   exit code 3 when the database needs an update
//   settings  the database address and the settings from the chart, into config.ini.php
use Piwik\Access;
use Piwik\Config;
use Piwik\DbHelper;
use Piwik\Plugin\Manager;
use Piwik\Updater;

const PIWIK_DOCUMENT_ROOT = '/var/www/html', PIWIK_INCLUDE_PATH = PIWIK_DOCUMENT_ROOT;
chdir(PIWIK_DOCUMENT_ROOT);
require PIWIK_DOCUMENT_ROOT . '/bootstrap.php';
require PIWIK_DOCUMENT_ROOT . '/core/bootstrap.php';
$site = json_decode(file_get_contents('/config/site.json'), true);
$secret = fn(string $n) => is_readable("/secrets/$n") ? rtrim(file_get_contents("/secrets/$n"), "\r\n") : '';
$file = PIWIK_USER_PATH . '/config/config.ini.php';
$mode = $argv[1];

if ($mode === 'install') {   // Matomo does not start without a file; this also replaces one from an install that stopped half way
    file_put_contents($file, "; <?php exit; ?> DO NOT REMOVE THIS LINE\n[General]\ninstallation_in_progress = 1\n");
}
if (!is_file($file)) { fwrite(STDERR, "$file is missing: restore it from your backup. It holds the key that passwords and API tokens depend on\n"); exit(1); }
(new Piwik\Application\Environment('cli'))->init();
$config = Config::getInstance();

if ($mode !== 'pending') {
    $want = $site['config'];
    $want['database'] = ['host' => getenv('CHART_DB_HOST'), 'port' => getenv('CHART_DB_PORT'), 'username' => getenv('CHART_DB_USER'),
        'password' => $secret('db-password'), 'dbname' => getenv('CHART_DB_NAME'), 'tables_prefix' => 'matomo_', 'schema' => getenv('CHART_DB_TYPE') === 'mariadb' ? 'Mariadb' : 'Mysql'];
    if ($mode === 'install') {
        $want['database'] += ['charset' => DbHelper::getDefaultCharset()];
        $want['General'] += ['salt' => Piwik\Common::generateUniqId(), 'installation_in_progress' => 1];
    }
    if (($want['mail']['transport'] ?? '') === 'smtp') { $want['mail']['password'] = $secret('smtp-password'); }
    foreach ($want as $section => $values) { $config->$section = array_merge((array) $config->$section, $values); }
    $config->forceSave();
}
Manager::getInstance()->loadActivatedPlugins();
Manager::getInstance()->loadPluginTranslations();

if ($mode === 'install') {
    DbHelper::createTables();
    DbHelper::createAnonymousUser();
    DbHelper::recordInstallVersion();
    Access::getInstance();
    Access::doAsSuperUser(function () use ($site, $secret) {
        Manager::getInstance()->installLoadedPlugins();
        $u = new Updater();
        if ($c = $u->getComponentUpdates()) { $u->updateComponents($c); }
        Updater::recordComponentSuccessfullyUpdated('core', Piwik\Version::VERSION);
        Piwik\Plugins\UsersManager\API::getInstance()->addUser($site['adminUser'], $secret('admin-password'), $site['adminEmail']);
        Piwik\Plugins\SitesManager\API::getInstance()->addSite($site['firstSite']['name'], $site['firstSite']['url'], timezone: $site['timezone'], currency: $site['currency']);
        Piwik\Plugins\SitesManager\API::getInstance()->setDefaultTimezone($site['timezone']);
        Piwik\Plugins\SitesManager\API::getInstance()->setDefaultCurrency($site['currency']);
        Piwik\Plugins\LanguagesManager\API::getInstance()->setLanguageForUser($site['adminUser'], $site['language']);
        // the last step: from here on the site counts as installed
        (new Piwik\Plugins\UsersManager\UserUpdater())->setSuperUserAccessWithoutCurrentPassword($site['adminUser'], true);
    });
    $g = $config->General;
    unset($g['installation_in_progress']);
    $config->General = $g;
    $config->forceSave();
    fwrite(STDERR, "Matomo is installed\n");
}
if ($mode === 'pending') { Access::getInstance(); exit(Access::doAsSuperUser(fn() => (new Updater())->getComponentUpdates()) ? 3 : 0); }
