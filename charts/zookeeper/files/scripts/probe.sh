#!/bin/bash
# probe.sh live: the program answers. probe.sh ready: it also belongs to a working majority.
exec 3<>/dev/tcp/127.0.0.1/2181 || exit 1
if [ "$1" = live ]; then printf ruok >&3; read -t 5 -r -N 4 a <&3; [ "$a" = imok ]; exit; fi
printf srvr >&3
while read -t 5 -r l <&3; do [[ $l == Mode:* ]] && exit 0; done
exit 1
