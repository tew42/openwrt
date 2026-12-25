#!/bin/sh
# List each device on the LAN and the port it is behind (lan1 or lan2).
sides() {
  NET=$(ip route | awk '$1 == "default" {print $3; exit}')
  L2=$(($(cat /sys/class/net/lan2/brport/port_no 2>/dev/null || echo 0)))
  (I=1; while [ $I -lt 255 ]; do
    ping -c 1 -W 2 "${NET%.*}.$I" >/dev/null 2>&1 &
    I=$((I + 1))
  done; wait)
  brctl showmacs br-lan > /tmp/macs
  ip neigh | awk -v l2=$L2 'NR == FNR {p[$2] = $1; next}
    {for (i = 1; i < NF; i++) if ($i == "lladdr" && ($(i + 1) in p))
      print (p[$(i + 1)] == l2 ? "lan2" : "lan1"), $1}' /tmp/macs - | sort
}
sides
