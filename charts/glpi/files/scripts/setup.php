<?php
// Install on an empty database, upgrade when the code is newer, then plugins and settings from the chart.
require __DIR__ . '/lib.php';
on_stop();
$site = json_decode(file_get_contents('/config/site.json'), true);

$lock = fopen(DATA . '/.chart-setup.lock', 'c');   // a Job of an earlier helm upgrade may still work
if (!flock($lock, LOCK_EX | LOCK_NB)) { say('waiting for another setup Job'); flock($lock, LOCK_EX) || exit(1); }

for ($i = 0; ($s = site_state(quiet: $i % 10 !== 9)) === 1; $i++) {   // show the error now and then
    if ($stopping) { exit(143); }
    if ($i === 0) { say('waiting for the database'); }
    sleep(3);
}
if ($s === NEWER_DB) { say('the database belongs to a newer GLPI than this image; GLPI cannot go back'); exit(1); }
if ($s === HALF && !is_file(INSTALLING)) { say('the database has GLPI tables but no version; empty it and start again'); exit(1); }
if (in_array($s, [CURRENT, OUTDATED], true) && !is_file(CONFIG . '/glpicrypt.key')) {
    say('glpicrypt.key is missing in ' . CONFIG . ': restore it from your backup, or passwords stored in GLPI cannot be read'); exit(1);
}

// GLPI's own configuration files only point to the chart's scripts.
foreach (['config_db.php' => "<?php\nrequire_once '/scripts/db.php';\n", 'cache.php' => "<?php\nreturn require '/scripts/cache.php';\n"] as $name => $text) {
    $f = CONFIG . "/$name";
    if (is_file($f) && file_get_contents($f) === $text) { continue; }
    if (is_file($f) && !is_file("$f.before-chart")) { rename($f, "$f.before-chart") || exit(1); }
    (file_put_contents("$f.new", $text) && rename("$f.new", $f)) || exit(1);
}

if ($s !== CURRENT) { touch(RUNNING) || exit(1); }
if ($s === EMPTY_DB || $s === HALF) {
    say($s === HALF ? 'an earlier install stopped half way: installing again' : 'installing');
    touch(INSTALLING) || exit(1);
    $rc = console('database:install', "--default-language={$site['language']}", '--no-telemetry', ...($s === HALF ? ['--force'] : []));
    if ($rc !== 0) { say("install failed ($rc)"); exit(1); }
}
if (is_file(INSTALLING)) {
    php(__DIR__ . '/accounts.php') === 0 || exit(1);
    unlink(INSTALLING);
}

require __DIR__ . '/plugins.php';
$plugins = plugins_to_do($site, $s);
plugins_fetch($plugins, $site) || exit(1);
if ($s === OUTDATED || ($plugins && $s === CURRENT)) {
    say(($s === OUTDATED ? 'upgrading' : 'changing plugins') . '; the site answers 503 until it is done');
    touch(RUNNING) || exit(1);
    sleep(5);   // requests that are being served may finish
}
if ($s === OUTDATED) {
    $rc = console('database:update', '--no-telemetry');
    if ($rc !== 0) { say("upgrade failed ($rc); the site stays closed"); exit(1); }
}
if (site_state(quiet: false) !== CURRENT) { say('the site is still not up to date'); exit(1); }
plugins_apply($plugins, $site) || exit(1);
$rc = php(__DIR__ . '/settings.php');
if ($rc !== 0) { say("settings failed ($rc)"); exit(1); }
if (is_file(RUNNING)) { console('cache:clear') === 0 || exit(1); }
file_put_contents(VERSION, basename(glob(GLPI . '/version/*')[0])) || exit(1);
if (is_file(RUNNING)) { unlink(RUNNING); }
say('done');
