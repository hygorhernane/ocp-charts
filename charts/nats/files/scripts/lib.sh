# For the pods with the nats command. as <user> <command ...>: runs nats as that user.
export NATS_URL=nats://$SERVER:$PORT NATS_TIMEOUT=20s   # patient: disks of a small cluster can pause for seconds
if [ "$TLS" = true ]; then export NATS_CA=/tls/ca.crt; [ "$TLS_VERIFY" = true ] && export NATS_CERT=/tls/tls.crt NATS_KEY=/tls/tls.key; fi
as() { NATS_USER=$1 NATS_PASSWORD=$(<"/secrets/$1-password") nats "${@:2}"; }
wait_ready() { for _ in $(seq 100); do as "$1" stream ls --names >/dev/null 2>&1 && return; sleep 3; done; echo "NATS does not answer"; as "$1" stream ls --names; exit 1; }
