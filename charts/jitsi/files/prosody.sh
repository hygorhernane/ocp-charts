#!/bin/bash
# Makes the accounts that may start a meeting (one file per account), then starts Prosody as the image does.
set -euo pipefail
mkdir -p /tmp/prosody/certs
for f in /users/*; do
  [ -f "$f" ] || continue
  prosodyctl --config /etc/prosody/prosody.cfg.lua register "${f##*/}" meet.jitsi "$(cat "$f")" >/dev/null 2>&1 ||
    { echo "account ${f##*/} could not be made" >&2; exit 1; }
  echo "account ${f##*/} is ready"
done
exec /usr/local/bin/jitsi-prosody-entrypoint
