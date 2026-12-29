<?php
// Install on an empty database, update when the code is newer, then the settings from the chart.
require __DIR__ . '/lib.php';
on_stop();
$site = site();

$lock = fopen(DATA . '/.chart-setup.lock', 'c');   // a Job of an earlier helm upgrade may still work
if (!flock($lock, LOCK_EX | LOCK_NB)) { say('waiting for another setup Job'); flock($lock, LOCK_EX) || exit(1); }

for ($i = 0; ($s = site_state(quiet: $i % 10 !== 9)) === NO_DB; $i++) {   // show the error now and then
    if ($stopping) { exit(143); }
    if ($i === 0) { say('waiting for the database'); }
    sleep(3);
}
$code = code_version();
$known = versions();
$ours = is_file(INSTALLING) && file_get_contents(INSTALLING) === db_name();   // an install of this chart, in this database
$interrupted = is_file(RUNNING);                                              // an earlier Job stopped while it worked
if ($s === EMPTY_DB && $known) { fail('the data volume belongs to an installed site, but the database is empty. Restore the database, or use a new data volume for a new site'); }
if ($s === HALF && !$ours) { fail('the database has tables but no complete ' . NAME . ' site; use an empty database'); }
if ($known && !in_array($code, $known, true) && version_compare($code, newest($known), '<')) {
    fail('the database belongs to ' . NAME . ' ' . newest($known) . "; $code cannot work with it. Going back needs the backup from before the update");
}

$first = $s !== INSTALLED || $ours;
if ($first) {
    touch(RUNNING) || exit(1);
    foreach (['admin-password' => secret('admin-password'), 'the administrator\'s mail address' => $site['adminEmail']] as $what => $v) {
        if ($v === '') { fail("$what is empty"); }
    }
    if ($s !== EMPTY_DB) { say('an earlier install stopped half way: installing again'); drop_tables(db()); }
    else { say('installing ' . NAME . " $code"); }
    put(INSTALLING, db_name());
    app_install($site);
    if (site_state(quiet: false) !== INSTALLED) { fail('the install is not complete'); }
    $known = [$code];
} elseif (!in_array($code, $known, true)) {
    if ($interrupted || app_pending()) {
        touch(RUNNING) || exit(1);
        say('updating the database for ' . NAME . " $code; the site answers 503 until it is done");
        sleep(5);   // requests that are being served may finish
        app_update();
        $known = [$code];
    } else {
        say(NAME . " $code needs no change of the database");
        $known[] = $code;
    }
}
app_settings($site, $first);
put(VERSIONS, implode("\n", $known) . "\n");
foreach ([INSTALLING, RUNNING] as $f) { if (is_file($f)) { unlink($f); } }
say('done');
