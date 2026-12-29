<?php
define('CLI_SCRIPT', true);
require '/var/www/html/config.php';
exit(time() - (int) get_config('tool_task', 'lastcronstart') < 600 ? 0 : 1);
