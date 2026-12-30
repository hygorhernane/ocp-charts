#!/bin/bash
# Passwords come from files, and reach Dashboards only through its own environment.
set -euo pipefail
export DASHBOARDS_PASSWORD="$(</secrets/dashboards-password)" COOKIE_PASSWORD="$(</secrets/cookie-password)"
[ ! -e /secrets/oidc-client-secret ] || export OIDC_CLIENT_SECRET="$(</secrets/oidc-client-secret)"
: > /tmp/company.crt; for f in /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem /company-ca/*.crt /company-ca/*.pem; do [ ! -e "$f" ] || { while IFS= read -r l || [ -n "$l" ]; do echo "$l"; done < "$f"; } >> /tmp/company.crt; done
exec node /opt/opensearch-dashboards/src/cli/dist --config /settings/opensearch_dashboards.yml
