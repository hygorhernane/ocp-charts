#!/bin/bash
# helm test: only the right password gets an answer, all nodes work together, and the catalogs answer.
. /scripts/ask.sh; started; bad=0; say() { echo "$*"; case $* in FAILED*) bad=1 ;; esac; }
r=$(TRINO_PASSWORD=wrong-password-123 ask 'SELECT 1' 2>&1) && say "FAILED: a wrong password was accepted" || case $r in *401*|*nauthorized*|*'Invalid credentials'*) say "ok: a wrong password is refused" ;; *) say "FAILED: $r" ;; esac
r=$(trino --server "$SERVER" --truststore-path /ca/ca.crt --user "$TRINO_USER" --execute 'SELECT 1' 2>&1 </dev/null) && say "FAILED: answered without a password" || case $r in *401*|*nauthorized*) say "ok: nobody gets in without a password" ;; *) say "FAILED: $r" ;; esac
for _ in $(seq 40); do n=$(ask "SELECT count(*) FROM system.runtime.nodes WHERE state = 'active'"); [ "${n:-0}" -ge "$NODES" ] && break; sleep 3; done
[ "${n:-0}" -ge "$NODES" ] && say "ok: $n nodes work together" || say "FAILED: $n nodes instead of $NODES"
for c in $(ask "SELECT catalog_name FROM system.metadata.catalogs WHERE catalog_name <> 'system'"); do
  n=$(ask "SELECT count(*) FROM \"$c\".information_schema.schemata") && say "ok: the catalog $c answers, $n schemas" || say "FAILED: the catalog $c does not answer"; done
[ "$DEMO" != true ] || { n=$(ask 'SELECT count(*) FROM tpch.sf1.lineitem'); [ "$n" = 6001215 ] && say "ok: $n rows of example data counted" || say "FAILED: the example data has $n rows"; }
exit $bad
