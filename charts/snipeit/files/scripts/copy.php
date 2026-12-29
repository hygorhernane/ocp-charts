<?php
// Copy the files nginx serves into the shared volume (/code), for clusters without image volumes.
require __DIR__ . '/lib.php';
$n = 0;
$it = new RecursiveIteratorIterator(new RecursiveCallbackFilterIterator(new RecursiveDirectoryIterator(PUBLIC_DIR, FilesystemIterator::SKIP_DOTS),
    fn($f, $k, $i) => !$f->isLink() && !in_array(substr($f->getPathname(), strlen(PUBLIC_DIR) + 1), NOT_PUBLIC, true)), RecursiveIteratorIterator::SELF_FIRST);
foreach ($it as $f) {
    $to = '/code' . substr($f->getPathname(), strlen(CODE));
    if (!is_dir(dirname($to))) { mkdir(dirname($to), 0775, true) || exit(1); }
    if ($f->isDir()) { is_dir($to) || mkdir($to, 0775) || exit(1); }
    else { copy($f->getPathname(), $to) || exit(1); $n++; }
}
say("copied $n files");
