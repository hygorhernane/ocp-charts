#!/bin/bash
# The name and the password for nginx, as a file in memory.
set -euo pipefail
umask 0027
printf '%s:{PLAIN}%s\n' "$UI_USER" "$(</secrets/ui-password)" > /auth/users
echo "chart: password for $UI_USER ready"
