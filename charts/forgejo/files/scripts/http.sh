# Small HTTP client in bash, because the image has no curl. api METHOD PATH [JSON]: answer in $body, number in $code.
api() {
  local m=$1 p=$2 d=${3:-} l len=-1 chunked= n h
  exec 3<>"/dev/tcp/$FORGEJO_HOST/3000" || { code=000 body=; return 1; }
  h="$m $p HTTP/1.1"$'\r\n'"Host: ${FORGEJO_NAME:-$FORGEJO_HOST:3000}"$'\r\n'"Connection: close"$'\r\n'"Accept: ${ACCEPT:-application/json}"$'\r\n'
  [ -z "${AUTH:-}" ] || h+="Authorization: $AUTH"$'\r\n'
  LC_ALL=C; [ -z "$d" ] || h+="Content-Type: ${CONTENT:-application/json}"$'\r\n'"Content-Length: ${#d}"$'\r\n'
  printf '%s\r\n%s' "$h" "$d" >&3
  IFS= read -r -t 60 l <&3; code=${l#* }; code=${code%% *}; body= location=
  while IFS= read -r -t 60 l <&3; do l=${l%$'\r'}; [ -n "$l" ] || break; case ${l,,} in transfer-encoding:*chunked*) chunked=1;; location:*) location=${l#*: };; esac; done
  if [ -n "$chunked" ]; then while IFS= read -r -t 60 n <&3; do n=$((16#${n%%[!0-9a-fA-F]*})); [ "$n" -gt 0 ] || break; IFS= read -r -N "$n" -t 60 l <&3; body+=$l; read -r -t 60 _ <&3; done
  else body=$(cat <&3 | tr -d '\0'); fi
  exec 3>&-; unset LC_ALL
}
field() { sed -nE "s/.*\"$1\":\"?([^\",}]*).*/\1/p" <<< "$body" | head -1; }
b64() { printf '%s' "$1" | base64 -w0; }
