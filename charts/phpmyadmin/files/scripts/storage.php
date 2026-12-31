<?php
// Makes the tables for saved queries, searches and settings: one set for every server in the list, and only what is missing.
require '/scripts/lib.php';
$chart = chart_settings(); $s = $chart['store']; $say = function (string $t) { fwrite(STDERR, "chart: $t\n"); };
mysqli_report(MYSQLI_REPORT_OFF);
for ($i = 1; ; $i++) {
    $db = mysqli_init(); $db->options(MYSQLI_OPT_CONNECT_TIMEOUT, 5);
    if ($s['tls']) { $db->ssl_set(null, null, chart_ca(), null, null); }
    if (@$db->real_connect($s['host'], $s['user'], rtrim((string) file_get_contents('/secrets/db-password'), "\r\n"), $s['name'], $s['port'], null, $s['tls'] ? MYSQLI_CLIENT_SSL : 0)) { break; }
    $say("waiting for the database for saved queries: {$db->connect_error}"); 
    if ($i >= 100 && in_array($db->connect_errno, [1044, 1045], true)) { exit(1); }      // wrong password: this does not get better by itself
    if ($i >= 100) { $say('phpMyAdmin starts without saved queries and settings; restart it when the database is back'); exit(0); }
    sleep(3);
}
$sql = preg_replace('/^(CREATE DATABASE|USE)\b.*?;/ms', '', (string) file_get_contents('/var/www/html/sql/create_tables.sql'));
foreach ($chart['servers'] as $x) {
    if (!$db->multi_query(str_replace('pma__', chart_prefix($x['name']), $sql))) { $say("FAILED: {$db->error}"); exit(1); }
    while (true) { if ($r = $db->store_result()) { $r->free(); } if (!$db->more_results()) { break; } if (!$db->next_result()) { $say("FAILED: {$db->error}"); exit(1); } }
}
$say('the tables for ' . count($chart['servers']) . ' servers are there');
