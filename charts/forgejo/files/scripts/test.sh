#!/bin/bash
# helm test: is Forgejo closed to strangers, does the administrator get in, and do code, large files and SSH work?
set -uo pipefail
. /scripts/http.sh
bad=0; say() { [ "$1" = 0 ] && echo "ok $2" || { echo "FAILED $2"; bad=1; }; }
AUTH= ; api GET /api/v1/repos/search; if [ "$PUBLIC" = true ]; then [ "$code" = 200 ]; say $? "strangers see public repositories ($code)"; else [ "$code" = 401 ] || [ "$code" = 403 ]; say $? "closed to strangers ($code)"; fi
api GET /metrics; [ "$code" = 401 ]; say $? "the metrics are closed to strangers ($code)"
AUTH="Bearer $(</secrets/metrics-token)"; api GET /metrics; [ "$code" = 200 ]; say $? "metrics: $(grep -c '^gitea_' <<< "$body") values of Forgejo"
AUTH="Basic $(b64 "$ADMIN_USER:wrong-password")"; api GET /api/v1/user; [ "$code" = 401 ]; say $? "a wrong password is refused ($code)"
p=$(</secrets/admin-password); AUTH="Basic $(b64 "$ADMIN_USER:$p")"; api GET /api/v1/user; [ "$(field is_admin)" = true ]; say $? "the administrator signs in ($code)"
r=chart-test-$RANDOM; api POST /api/v1/user/repos "{\"name\":\"$r\",\"private\":true,\"default_branch\":\"main\"}"; [ "$code" = 201 ]; say $? "make a repository ($code)"
export HOME=/tmp GIT_TERMINAL_PROMPT=0 GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
cd /tmp; rm -rf a b; git init -q -b main a; echo "hello $r" > a/hello.txt; git -C a add .; git -C a commit -qm "First"; u=http://$FORGEJO_HOST:3000/$ADMIN_USER/$r.git; h="http.extraHeader=Authorization: $AUTH"
git -C a -c "$h" push -q "$u" main 2>/tmp/err && git -c "$h" clone -q "$u" b 2>>/tmp/err; [ "$(cat b/hello.txt 2>/dev/null)" = "hello $r" ]; say $? "code goes in and comes back with git $(head -c 300 /tmp/err)"
git clone -q "$u" c 2>/dev/null; [ $? != 0 ]; say $? "a stranger cannot fetch it"
t="large file $r"; o=$(printf '%s' "$t" | sha256sum); o=${o%% *}; L=/$ADMIN_USER/$r.git/info/lfs/objects
CONTENT=application/vnd.git-lfs+json ACCEPT=application/vnd.git-lfs+json; api POST $L/batch "{\"operation\":\"upload\",\"transfers\":[\"basic\"],\"objects\":[{\"oid\":\"$o\",\"size\":${#t}}]}"; CONTENT=application/octet-stream; api PUT $L/$o/${#t} "$t"; c=$code; ACCEPT='*/*'; api GET $L/$o; unset CONTENT ACCEPT
[ "$body" = "$t" ]; say $? "large files (LFS) go in ($c) and come back ($code)"
api DELETE /api/v1/repos/$ADMIN_USER/$r; [ "$code" = 204 ]; say $? "the test repository is gone again ($code)"
if [ -n "$SSH_SERVICE" ]; then l=; exec 4<>"/dev/tcp/$SSH_SERVICE/$SSH_PORT" && IFS= read -r -t 10 l <&4; case $l in SSH-2.0-*) true;; *) false;; esac; say $? "SSH answers (${l%$'\r'})"; fi
if [ "$DEMO" = true ]; then api GET /api/v1/repos/example/web-shop/pulls/3; [ "$(field title)" != "" ] && [ "$code" = 200 ]; say $? "the example is there: $(sed -nE 's/.*"title":"([^"]*)".*/\1/p' <<< "$body" | head -1)"; fi
exit $bad
