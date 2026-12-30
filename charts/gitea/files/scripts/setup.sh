#!/bin/bash
# Before every start: settings, database, administrator and company sign-in. The pods start one after the other, so this never
# runs twice at the same time.
set -euo pipefail
umask 0077
cat /settings/app.ini > /config/app.ini
if [ -d /ca-sources ]; then
  cat /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem > /config/ca.pem
  for f in /ca-sources/*.crt /ca-sources/*.pem; do [ ! -e "$f" ] || { echo; cat "$f"; } >> /config/ca.pem; done
fi
if [ -n "${CACHE_ADDRESS:-}" ]; then      # one address with the password in it, as Gitea wants it, each use in a database of its own
  p=; [ ! -s /cache/cache-password ] || p=$(</cache/cache-password)
  e=; for ((i=0;i<${#p};i++)); do c=${p:i:1}; case $c in [A-Za-z0-9._~-]) e+=$c;; *) printf -v c '%%%02X' "'$c"; e+=$c;; esac; done
  u() { printf '%s://:%s@%s/%s?pool_size=100&idle_timeout=180s' "$CACHE_SCHEME" "$e" "$CACHE_ADDRESS" "$1"; }
  export GITEA__session__PROVIDER_CONFIG=$(u 0) GITEA__cache__HOST=$(u 1) GITEA__queue__CONN_STR=$(u 2) GITEA__global_lock__SERVICE_CONN_STR=$(u 3)
fi
for i in $(seq 60); do
  if gitea-entrypoint migrate > /tmp/migrate 2>&1; then break; fi
  [ "$i" -lt 60 ] || { echo "chart: the database is not ready:"; tail -n 15 /tmp/migrate; exit 1; }
  [ $((i % 5)) -ne 1 ] || echo "chart: waiting for the database"; sleep 3
done
echo "chart: database ready"
g() { gitea "$@" --config /config/app.ini; }
if g admin user list 2>/dev/null | grep -qE "^[0-9]+ +$ADMIN_USER "; then echo "chart: administrator $ADMIN_USER exists"
else g admin user create --admin --username "$ADMIN_USER" --email "$ADMIN_EMAIL" --password "$(</secrets/admin-password)" --must-change-password=false >/dev/null; echo "chart: administrator $ADMIN_USER made"; fi
if [ -n "${OIDC_NAME:-}" ]; then
  a=(--name "$OIDC_NAME" --provider openidConnect --key "$OIDC_CLIENT_ID" --secret "$(</oidc/oidc-client-secret)" --auto-discover-url "${OIDC_ISSUER%/}/.well-known/openid-configuration" --group-claim-name "$OIDC_GROUPS_CLAIM" --admin-group "$OIDC_ADMIN_GROUP")
  for s in $OIDC_SCOPES; do a+=(--scopes "$s"); done
  [ -z "$OIDC_ALLOWED_GROUP" ] || a+=(--required-claim-name "$OIDC_GROUPS_CLAIM" --required-claim-value "$OIDC_ALLOWED_GROUP")
  id=$(g admin auth list 2>/dev/null | sed -nE "s/^([0-9]+)[[:space:]]+$OIDC_NAME[[:space:]].*/\1/p")
  if [ -n "$id" ]; then g admin auth update-oauth --id "$id" "${a[@]}" >/dev/null; else g admin auth add-oauth "${a[@]}" >/dev/null; fi
  echo "chart: sign-in with $OIDC_NAME ready"
fi
