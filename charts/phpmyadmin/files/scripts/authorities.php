<?php
// One list of certificate authorities for PHP: the public ones and yours.
$n = 0;
foreach (['/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem', ...glob('/ca-sources/*/*.{crt,pem}', GLOB_BRACE)] as $f) {
    $t = (string) file_get_contents($f); if (!str_contains($t, 'BEGIN CERTIFICATE')) { continue; }
    if (file_put_contents('/ca/ca.pem', $t . "\n", $n++ ? FILE_APPEND : 0) === false) { exit(1); }
}
fwrite(STDERR, "chart: certificate authorities from $n files\n");
