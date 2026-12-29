<?php
// Exit code: 0 installed and up to date, 10 empty database, 11 upgrade pending, 14 database newer than the code,
// 15 half-finished install. Anything else: the database does not answer yet.
define('CLI_SCRIPT', true);
define('CACHE_DISABLE_ALL', true);
require '/var/www/html/config.php';
if (!$DB->get_tables(false)) { exit(10); }
if (empty($CFG->version) || empty($CFG->rolesactive)) { exit(15); }
$version = null;
require "$CFG->dirroot/version.php";
if ($version < $CFG->version) { exit(14); }
exit(moodle_needs_upgrading(false) ? 11 : 0);
