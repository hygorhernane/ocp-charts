#!/bin/bash
# Makes a certificate signed by the CA in /ca. certificate.sh <file> <common name> <unit> <name in the certificate> ...
set -euo pipefail
file=$1; cn=$2; unit=$3; shift 3; names=
for n in "$@"; do if [[ $n =~ ^[0-9.]+$|: ]]; then names+=",IP:$n"; else names+=",DNS:$n"; fi; done
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
openssl genpkey -quiet -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$file.key"
openssl req -new -key "$file.key" -subj "/O=$CLUSTER_ID/OU=$unit/CN=$cn" -out "$t/csr"
{ echo "extendedKeyUsage=serverAuth,clientAuth"; echo "keyUsage=digitalSignature"; echo "basicConstraints=critical,CA:FALSE"; [ -z "$names" ] || echo "subjectAltName=${names#,}"; } > "$t/ext"
openssl x509 -req -in "$t/csr" -CA /ca/ca.crt -CAkey /ca/ca.key -set_serial "0x$(openssl rand -hex 16)" -days 825 -sha256 -extfile "$t/ext" -out "$file.crt" 2>/dev/null
chmod 0640 "$file.key" "$file.crt"
