<?php
// Copy Moodle's code into the shared volume (/code), for clusters without image volumes and for start-up plugins.
$from = '/var/www/html';
$n = 0;
$it = new RecursiveIteratorIterator(new RecursiveDirectoryIterator($from, FilesystemIterator::SKIP_DOTS), RecursiveIteratorIterator::SELF_FIRST);
foreach ($it as $f) {
    $to = '/code/' . $it->getSubPathname();
    if ($f->isDir()) { is_dir($to) || mkdir($to, 0775) || exit(1); }
    else { copy($f->getPathname(), $to) || exit(1); $n++; }
}
fwrite(STDERR, "copied $n files\n");
