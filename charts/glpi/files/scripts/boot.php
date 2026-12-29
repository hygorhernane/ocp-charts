<?php
// Start GLPI for a command-line script.
require '/var/www/html/vendor/autoload.php';
(new \Glpi\Kernel\Kernel())->boot();
