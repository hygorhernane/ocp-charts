<?php
// The other pods start when the setup for their version and values has finished.
require __DIR__ . '/lib.php';
for ($i = 0; @file_get_contents(DONE) !== mark(); $i++) { if ($i % 15 === 0) { say('waiting for the setup'); } sleep(2); }
say('the setup is done');
