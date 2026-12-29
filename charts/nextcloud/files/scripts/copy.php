<?php
// Copy the files nginx looks at into the shared volume (/code), for clusters without image volumes.
$from = '/var/www/html';
$skip = ['lib', '3rdparty', 'config', 'data', 'tests'];   // never served
$n = 0;
$it = new RecursiveIteratorIterator(new RecursiveCallbackFilterIterator(new RecursiveDirectoryIterator($from, FilesystemIterator::SKIP_DOTS),
    fn($f, $k, $i) => !$f->isLink() && !in_array(substr($f->getPathname(), strlen($from) + 1), $skip, true)), RecursiveIteratorIterator::SELF_FIRST);
foreach ($it as $f) {
    $to = '/code/' . substr($f->getPathname(), strlen($from) + 1);
    if ($f->isDir()) { is_dir($to) || mkdir($to, 0775) || exit(1); }
    else { copy($f->getPathname(), $to) || exit(1); $n++; }
}
fwrite(STDERR, "copied $n files\n");
