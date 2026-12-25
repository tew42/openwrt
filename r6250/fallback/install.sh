#!/bin/sh
# Set up the safety net on the router. Run it next to check.sh:
#   sh install.sh IMAGE_URL SHA256
# IMAGE_URL is a known good image, SHA256 its checksum. Any reboot uses up the
# safety net, so run this right before flashing the test image.
set -e
[ $# = 2 ] || { sed -n '3,5s/^# *//p' "$0"; exit 1; }
mkdir -p /etc/fallback
wget -O /etc/fallback/official.chk "$1"
echo "$2  /etc/fallback/official.chk" | sha256sum -c
cp check.sh /etc/fallback/
echo 'setsid sh /etc/fallback/check.sh >/dev/null 2>&1 &' > /etc/uci-defaults/99-fallback
grep -q fallback /etc/sysupgrade.conf ||
	printf '/etc/fallback/\n/etc/uci-defaults/99-fallback\n' >> /etc/sysupgrade.conf
sh /etc/fallback/check.sh test
