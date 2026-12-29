<?php
// Copy the files nginx serves (public/) into the shared volume (/code), for clusters without image volumes.
$from = '/var/www/html/public';
$n = 0;
is_dir('/code/public') || mkdir('/code/public', 0775) || exit(1);
$it = new RecursiveIteratorIterator(new RecursiveDirectoryIterator($from, FilesystemIterator::SKIP_DOTS), RecursiveIteratorIterator::SELF_FIRST);
foreach ($it as $f) {
    $to = '/code/public/' . $it->getSubPathname();
    if ($f->isDir()) { is_dir($to) || mkdir($to, 0775) || exit(1); }
    else { copy($f->getPathname(), $to) || exit(1); $n++; }
}
fwrite(STDERR, "copied $n files\n");
