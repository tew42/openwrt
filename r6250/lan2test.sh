#!/bin/sh
# Timed test: put lan2 in the bridge for a while, then always take it out.
# A short loop is normal until the STP devices have heard each other. Stops early if
# the switch still sees its own packets come back after GRACE seconds.
# Nothing is saved: a reboot also takes lan2 out again.
SECS=${1:-120}
GRACE=10
OUT=/tmp/lan2test
loops() { dmesg | grep -c 'own address'; }
rx() { cat /sys/class/net/lan1/statistics/rx_packets; }
seen() { # devices learned behind a port
  N=$(($(cat /sys/class/net/$1/brport/port_no)))
  brctl showmacs br-lan | awk -v n=$N '$1 == n && $3 == "no"' | wc -l
}
lan2_out() { ip link set lan2 down; ip link set lan2 nomaster; }

GW=$(ip route | awk '$1 == "default" {print $3; exit}')
L0=$(loops)
R0=$(rx)
T0=$(date +%s)
LOST=0
BEFORE=$(seen lan1)
hellos() { exec tcpdump -i "$1" -nn -e -l --immediate-mode ether dst 01:80:c2:00:00:00; }
hellos lan1 > $OUT.lan1 2>/dev/null & P1=$!
hellos lan2 > $OUT.lan2 2>/dev/null & P2=$!
(sleep $((SECS + 30)); lan2_out) & P3=$!

ip link set lan2 down
ip link set lan2 master br-lan
ip link set lan2 up
while T=$(($(date +%s) - T0)); [ $T -lt "$SECS" ]; do
  L=$(loops)
  [ $T -le $GRACE ] && L1=$L
  [ "$L" = "$L1" ] || break
  ping -c 1 -W 1 "$GW" >/dev/null 2>&1 || LOST=$((LOST + 1))
  ping -c 1 -W 1 "${GW%.*}.254" >/dev/null 2>&1
done
SPEED="lan1 $(cat /sys/class/net/lan1/speed), lan2 $(cat /sys/class/net/lan2/speed)"
AFTER="$(seen lan1) behind lan1, $(seen lan2) behind lan2"
lan2_out
kill $P1 $P2 $P3

{
  echo "ran $T of $SECS seconds, loop warnings: $((L1 - L0)) in the first $GRACE seconds, $((L - L1)) later"
  echo "packets per second on lan1: $((($(rx) - R0) / T))"
  echo "router did not answer: $LOST times"
  echo "devices before: $BEFORE behind lan1; at the end: $AFTER"
  echo "link speed: $SPEED"
  for P in lan1 lan2; do
    echo "hellos on $P (time, sender):"
    awk '/ > / {print substr($1, 1, 8), $2}' $OUT.$P
  done
  echo "kernel messages:"
  dmesg | grep -E 'lan2|own address' | tail -40
} > $OUT.txt
