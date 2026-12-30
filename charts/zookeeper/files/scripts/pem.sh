#!/bin/bash
# pem.sh CERTIFICATE KEY: both in one text, as ZooKeeper reads it. It knows only keys that begin with "BEGIN PRIVATE KEY" (PKCS#8);
# Helm and cert-manager write RSA keys the older way (PKCS#1), so those get the missing frame around them.
set -euo pipefail
cat "$1"; echo
first=$(grep -m1 -e '-----BEGIN' "$2" || true)
case $first in
  *"BEGIN PRIVATE KEY"*) cat "$2";;
  *"BEGIN RSA PRIVATE KEY"*)
    text=$(sed -n '/BEGIN RSA/,/END RSA/{/-----/d;p}' "$2"); n=$(base64 -d <<<"$text" | wc -c)
    two() { printf '\\x%02x\\x%02x' $(($1 / 256)) $(($1 % 256)); }
    echo "-----BEGIN PRIVATE KEY-----"
    { printf '\x30\x82'"$(two $((n + 22)))"'\x02\x01\x00\x30\x0d\x06\x09\x2a\x86\x48\x86\xf7\x0d\x01\x01\x01\x05\x00\x04\x82'"$(two "$n")"; base64 -d <<<"$text"; } | base64 -w 64
    echo "-----END PRIVATE KEY-----";;
  *) echo "chart: the key $2 begins with '$first'. ZooKeeper reads only PKCS#8 (BEGIN PRIVATE KEY); with cert-manager: privateKey: {encoding: PKCS8}" >&2; exit 1;;
esac
