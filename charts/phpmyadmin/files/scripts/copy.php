<?php
// Copies phpMyAdmin's files for nginx, on clusters that cannot mount an image as a volume.
$from = '/var/www/html'; $to = '/code/var/www/html'; $n = 0; is_dir($to) || mkdir($to, 0775, true);
foreach (new RecursiveIteratorIterator(new RecursiveDirectoryIterator($from, FilesystemIterator::SKIP_DOTS), RecursiveIteratorIterator::SELF_FIRST) as $f) {
    $x = $to . substr($f->getPathname(), strlen($from)); if ($f->isDir()) { is_dir($x) || mkdir($x, 0775) || exit(1); } else { copy($f->getPathname(), $x) || exit(1); $n++; }
}
fwrite(STDERR, "chart: copied $n files\n");
