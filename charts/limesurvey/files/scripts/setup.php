<?php
// Install on an empty database, update when the code is newer, then the settings from the chart.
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
$code = code_version('versionnumber');
$ours = is_file(INSTALLING) && file_get_contents(INSTALLING) === db_name();   // an install of this chart, in this database
if ($s === NEWER_DB) { say("the database belongs to a newer LimeSurvey than $code; LimeSurvey cannot go back"); exit(1); }
if ($s === BROKEN) { say('an earlier database update stopped half way. Restore the database backup from before the update; the site stays closed'); exit(1); }
if ($s === HALF && !$ours) { say('the database has LimeSurvey tables but no complete install; empty it and start again'); exit(1); }
if ($s === EMPTY_DB && is_file(DBVERSION)) {
    say('the data volume belongs to an installed site, but the database is empty. Restore the database, or use a new data volume for a new site'); exit(1);
}
if (in_array($s, [CURRENT, OUTDATED], true) && !$ours && !is_file(KEYS)) {
    say(KEYS . ' is missing: restore it from your backup, or encrypted answers and passwords cannot be read'); exit(1);
}

if ($s !== CURRENT || $ours) { touch(RUNNING) || exit(1); }
if ($s === EMPTY_DB || $s === HALF) {
    foreach (['admin-password' => secret('admin-password'), 'limesurvey.admin.email' => $site['adminEmail']] as $what => $v) {
        if ($v === '') { say("$what is empty"); exit(1); }
    }
    if ($s === HALF) {
        say('an earlier install stopped half way: installing again');
        $db = db();
        $pg = getenv('CHART_DB_TYPE') === 'postgresql';
        if (!$pg) { $db->exec('SET FOREIGN_KEY_CHECKS = 0'); }
        foreach (tables($db) as $t) { $db->exec('DROP TABLE ' . ($pg ? "\"$t\" CASCADE" : "`$t`")); }
        $db = null;
    } else {
        say("installing LimeSurvey $code");
    }
    file_put_contents(INSTALLING, db_name()) || exit(1);
    $ours = true;
    $rc = console('install', $site['adminUser'], secret('admin-password'), $site['adminName'], $site['adminEmail'], '1');
    if ($rc !== 0) { say("install failed ($rc)"); exit(1); }
}
if ($s === OUTDATED) {
    say('updating the database for LimeSurvey ' . $code . '; the site answers 503 until it is done');
    sleep(5);   // requests that are being served may finish
    $rc = console('updatedb');
    if ($rc !== 0) { say("update failed ($rc); the site stays closed"); exit(1); }
}
if (($now = site_state(quiet: false)) !== CURRENT) { say("the site is still not up to date (state $now)"); exit(1); }
if ((@file_get_contents(VERSION) ?: '') !== $code) {   // cached templates and texts of another version
    foreach (glob(DATA . '/tmp/runtime/{cache,twig_cache}', GLOB_BRACE) as $dir) {
        $it = new RecursiveIteratorIterator(new RecursiveDirectoryIterator($dir, FilesystemIterator::SKIP_DOTS), RecursiveIteratorIterator::CHILD_FIRST);
        foreach ($it as $f) { $f->isDir() ? @rmdir($f->getPathname()) : @unlink($f->getPathname()); }
    }
}
$rc = console('chart', ...($ours ? ['first'] : []));
if ($rc !== 0) { say("settings failed ($rc)"); exit(1); }
if (!is_file(KEYS)) { say(KEYS . ' was not created'); exit(1); }
foreach ([VERSION => $code, DBVERSION => code_version('dbversionnumber')] as $f => $text) {
    (file_put_contents("$f.new", $text) && rename("$f.new", $f)) || exit(1);
}
foreach ([INSTALLING, RUNNING] as $f) { if (is_file($f)) { unlink($f); } }
say('done');
