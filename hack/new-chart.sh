#!/usr/bin/env bash
# Create charts/<name> from scaffold/app.
# Usage: hack/new-chart.sh <name> "<Display Name>" "<one-line description>"
set -euo pipefail
name=${1:?name}; display=${2:?display name}; desc=${3:?description}
[[ $name =~ ^[a-z0-9]([-a-z0-9]*[a-z0-9])?$ ]] || { echo "invalid chart name: $name" >&2; exit 1; }
root=$(cd "$(dirname "$0")/.." && pwd); dst="$root/charts/$name"
[[ -e $dst ]] && { echo "exists: $dst" >&2; exit 1; }
cp -r "$root/scaffold/app" "$dst"
grep -rl 'APP_' "$dst" | xargs sed -i -e "s|APP_NAME|$name|g" -e "s|APP_DISPLAY_NAME|$display|g" -e "s|APP_DESCRIPTION|$desc|g"
echo "created $dst; next: icon.svg, image, values, templates; then: helm dependency update $dst && helm lint $dst"
