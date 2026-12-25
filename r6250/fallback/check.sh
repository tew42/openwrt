#!/bin/sh
# Safety net for the first boot of a test image, started once by
# /etc/uci-defaults/99-fallback. If the router (default gateway) cannot be
# reached for 10 minutes, save the kernel log and flash the official image.
# "check.sh test" only reports whether the router answers.
DIR=/etc/fallback

reachable() {
  GW=$(ip route | awk '$1 == "default" {print $3; exit}')
  [ -n "$GW" ] && ping -c 1 -W 2 "$GW" >/dev/null 2>&1
}

if [ "$1" = test ]; then
  if reachable; then echo "router answers: OK"; else echo "router does NOT answer"; fi
  exit
fi

N=0
while [ $N -lt 60 ]; do
  if reachable; then
    logger -t fallback "router reachable, keeping this image"
    exit 0
  fi
  N=$((N + 1))
  sleep 10
done
dmesg > $DIR/failed-dmesg.txt
ip addr > $DIR/failed-ip.txt
sync
sysupgrade $DIR/official.chk
