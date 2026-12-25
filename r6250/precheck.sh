#!/bin/sh
# R6250 pre-check before building an image that uses switch port 8 (gmac2/eth2)
# as the CPU port. Run as root on the switch:   sh precheck.sh
#
# READ-ONLY. It reads /proc, /sys, the logs, a few files in /etc, and the
# read-only flash device of the "nvram" partition. It writes no files, changes
# no setting or link, and leaves lan2 alone. Takes about 25 s, most of it one
# 20 s wait between two counter readings. Ctrl-C is harmless.
#
# Safe to paste: MAC addresses are cut to the last two bytes. No IP addresses,
# keys, Wi-Fi or VPN settings are printed. Installed package names are.

PATH=/usr/sbin:/usr/bin:/sbin:/bin
FAILS=0
WARNS=0
trap 'echo; echo "Interrupted. Nothing was changed."; exit 130' INT TERM

pass() { echo "PASS  $*"; }
info() { echo "INFO  $*"; }
warn() { echo "WARN  $*"; WARNS=$((WARNS + 1)); }
fail() { echo "FAIL  $*"; FAILS=$((FAILS + 1)); }

have()  { command -v "$1" >/dev/null 2>&1; }
rd()    { [ -r "$1" ] && head -n 1 "$1" 2>/dev/null; }          # first line of a file
hex()   { hexdump -v -e '1/1 "%02x"' 2>/dev/null; }             # stdin as hex digits
dtstr() { [ -r "$1" ] && tr -d '\000' < "$1"; }                 # device tree string
lower() { echo "$1" | tr 'A-F' 'a-f'; }
short() { echo "${1:-none}" | sed 's/^..:..:..:..:/xx:xx:xx:xx:/'; }
node()  { basename "$(readlink -f "/sys/class/net/$1/device/of_node" 2>/dev/null)" 2>/dev/null; }
klog()  { dmesg 2>/dev/null; have logread && logread 2>/dev/null; }

echo "== R6250 pre-check (read-only) =="

echo "-- 1. Device and software"
# The patch is only for this board.
BOARD=$(rd /tmp/sysinfo/board_name)
if [ "$BOARD" = "netgear,r6250-v1" ]; then
	pass "board is $BOARD"
else
	fail "board is '${BOARD:-unknown}', expected netgear,r6250-v1"
fi
info "$(grep -E '^DISTRIB_(RELEASE|REVISION|TARGET)=' /etc/openwrt_release 2>/dev/null | cut -d"'" -f2 | tr '\n' ' ')kernel $(uname -r)"

echo "-- 2. NVRAM location (the most important check)"
# The new image reads its MAC address from NVRAM at flash offset 0x80000. If
# NVRAM is not exactly there, no network port comes up after flashing. So
# anything that cannot be confirmed here counts as FAIL.
MTD=$(grep '"nvram"' /proc/mtd 2>/dev/null | head -n 1 | cut -d: -f1)
NVMAC=""
if [ -z "$MTD" ]; then
	fail "no flash partition named nvram"
else
	OFF=$(rd "/sys/class/mtd/$MTD/offset")
	SIZE=$(rd "/sys/class/mtd/$MTD/size")
	TYPE=$(rd "/sys/class/mtd/$MTD/type")
	if [ "$OFF" = 524288 ]; then
		pass "nvram ($MTD) starts at 524288 (0x80000)"
	else
		fail "nvram ($MTD) starts at '${OFF:-unreadable}', expected 524288 (0x80000)"
	fi
	if [ "$TYPE" = nand ]; then
		pass "nvram is on NAND flash"
	else
		fail "nvram flash type is '${TYPE:-unreadable}', expected nand"
	fi
	if [ "$SIZE" = 1572864 ]; then
		pass "nvram size is 1572864 (0x180000)"
	else
		warn "nvram size is '${SIZE:-unreadable}', expected 1572864 (0x180000)"
	fi

	RO=/dev/${MTD}ro
	HDR=$(dd if="$RO" bs=8 count=1 2>/dev/null | hex)
	case "$HDR" in
	"")
		fail "cannot read $RO (are you root?)"
		;;
	464c5348????????)
		pass "nvram starts with FLSH"
		# Data length: 4 bytes, lowest byte first.
		H=${HDR#????????}
		A=${H%??????}; H=${H#??}
		B=${H%????};   H=${H#??}
		C=${H%??};     D=${H#??}
		LEN=$((0x$D$C$B$A))
		if [ "$LEN" -gt 20 ] && [ "$LEN" -le 1572864 ]; then
			pass "nvram data length is plausible ($LEN bytes)"
		else
			fail "nvram data length is $LEN, expected 21 to 1572864"
		fi
		;;
	*)
		fail "nvram starts with '$(echo "$HDR" | cut -c1-8)', expected 464c5348 (FLSH)"
		;;
	esac
	# Only this one variable is picked out, nothing else from NVRAM is shown.
	NVMAC=$(dd if="$RO" bs=65536 count=2 2>/dev/null | tr '\000' '\n' | sed -n 's/^et0macaddr=//p' | head -n 1)
fi

echo "-- 3. MAC address"
# The new CPU interface takes et0macaddr. If that equals today's address, the
# switch keeps its MAC, and with it any fixed IP your router gives it.
NVMAC=$(lower "$NVMAC")
NOW=$(lower "$(rd /sys/class/net/eth0/address)")
X='[0-9a-f][0-9a-f]'
if echo "$NVMAC" | grep -q "^$X:$X:$X:$X:$X:$X\$"; then
	pass "et0macaddr is present and well formed"
	if [ "$NVMAC" = "$NOW" ]; then
		pass "et0macaddr equals today's address ($(short "$NOW"))"
	else
		warn "et0macaddr ($(short "$NVMAC")) differs from today's address ($(short "$NOW"))"
	fi
else
	fail "et0macaddr is missing or malformed in nvram"
fi

echo "-- 4. New CPU path: gmac2 (eth2) and switch port 8"
# eth2 carries all traffic of the switch itself afterwards. Down is normal now.
N=$(node eth2)
if [ "$N" = "ethernet@26000" ]; then
	pass "eth2 exists and is gmac2 (now $(rd /sys/class/net/eth2/operstate))"
else
	fail "eth2 is '${N:-missing}', expected ethernet@26000"
fi
# Today the ports must run over eth0, the layout the patch was written for.
TAG=$(rd /sys/class/net/eth0/dsa/tagging)
LINK=$(rd /sys/class/net/lan1/iflink)
if [ "$TAG" = brcm ] && [ -n "$LINK" ] && [ "$LINK" = "$(rd /sys/class/net/eth0/ifindex)" ]; then
	pass "lan1 runs over eth0 with brcm tags today"
else
	warn "lan1 over eth0 with brcm tags not confirmed (tagging '${TAG:-none}')"
fi
# The patch only switches port 8 on. Its wiring must already be described.
DT=/sys/firmware/devicetree/base
P8=$DT/ethernet-switch@18007000/ports/port@8
G2=$DT/axi@18000000/ethernet@26000
A=$(hex < "$P8/ethernet" 2>/dev/null)
B=$(hex < "$G2/phandle" 2>/dev/null)
if [ -n "$A" ] && [ "$A" = "$B" ] && [ -d "$P8/fixed-link" ]; then
	pass "port 8 is described and wired to gmac2 (status now: $(dtstr "$P8/status"))"
else
	fail "port 8 wiring to gmac2 not confirmed in the device tree"
fi
# The new NVRAM node needs this address range to itself.
CLASH=$(sed 's/^ *//' /proc/iomem 2>/dev/null | while IFS='- ' read -r S E REST; do
	case "$S$E" in *[!0-9a-f]* | "") continue ;; esac
	[ $((0x$S)) -ge $((0x1c000000)) ] && [ $((0x$S)) -le $((0x1c1fffff)) ] &&
		[ $((0x$E)) -ge $((0x1c080000)) ] && echo "$S-$E $REST"
done)
if [ -n "$CLASH" ]; then
	fail "address range for nvram already in use: $CLASH"
elif grep -q '^ *0*[1-9a-f][0-9a-f]*-' /proc/iomem 2>/dev/null; then
	pass "address range for nvram is free"
else
	warn "address range for nvram not confirmed (/proc/iomem not readable, are you root?)"
fi
# Port 8 was shown to work on revision 5 of this chip. Revision 2 is expected here.
CHIP=$(klog | sed -n 's/.*found switch: //p' | head -n 1)
case "$CHIP" in
BCM53011*) pass "switch chip is $CHIP" ;;
"") warn "switch chip not in the log any more (long uptime)" ;;
*) warn "switch chip is $CHIP, expected BCM53011" ;;
esac

echo "-- 5. Settings that name eth0, eth1 or eth2"
# The ports move from eth0 to eth2, so such settings would stop working.
HITS=""
for F in /etc/config/* /etc/rc.local /etc/sysctl.conf /etc/sysctl.d/* /etc/crontabs/* /etc/hotplug.d/*/*; do
	[ -f "$F" ] || continue
	L=$(grep -nE '(^|[^a-zA-Z0-9_])eth[0-2]([^0-9]|$)' "$F" 2>/dev/null | cut -d: -f1 | tr '\n' ' ')
	[ -n "$L" ] && HITS=1 && warn "$F names one on line $L"
done
[ -z "$HITS" ] && pass "none found"

echo "-- 6. State now, to compare with later"
B=/sys/class/net/br-lan/bridge
STP=$(rd $B/stp_state)
info "br-lan: STP ${STP:-?} (0 is off), priority $(rd $B/priority)"
for P in lan1 lan2 lan3 lan4 wan; do
	S=/sys/class/net/$P
	[ -d "$S" ] || continue
	info "$P: $(rd "$S/operstate"), $(rd "$S/speed" 2>/dev/null) Mbit/s, bridge port state $(rd "$S/brport/state")"
done
[ "$STP" = 0 ] && [ "$(rd /sys/class/net/lan2/operstate)" = up ] &&
	warn "lan2 is up while STP is off: the loop may be active right now"
info "'own address' loop warnings in the kernel log: $(dmesg 2>/dev/null | grep -c 'own address')"
MEM=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo 2>/dev/null)
if [ "${MEM:-0}" -ge 40000 ]; then
	pass "enough free memory to load an image ($MEM kB)"
else
	warn "only ${MEM:-?} kB memory free, 40000 is comfortable for loading an image"
fi
info "up for $(cut -d. -f1 /proc/uptime 2>/dev/null) s"

echo "-- 7. For the build: packages you installed"
if [ -r /etc/apk/world ]; then
	info "$(tr '\n' ' ' < /etc/apk/world)"
else
	warn "/etc/apk/world not found"
fi

echo "-- 8. Are spanning tree messages getting lost? (20 s)"
# The chip counts multicast frames arriving on the ports, and those it passes
# to the CPU on port 5. With only lan1 facing the mesh, a gap of about 10 in
# 20 s fits one lost message every 2 s. This never affects the verdict.
count() { ethtool -S "$1" 2>/dev/null | awk -v k="$2:" '$1 == k {print $2; exit}'; }
arrived() {
	SUM=0
	for P in lan1 lan2 lan3 lan4 wan; do
		V=$(count $P RxMulticastPkts)
		SUM=$((SUM + ${V:-0}))
	done
	echo $SUM
}
if have ethtool && [ -n "$(count eth0 p05_TxMulticastPkts)" ]; then
	R1=$(arrived); C1=$(count eth0 p05_TxMulticastPkts)
	sleep 20
	R2=$(arrived); C2=$(count eth0 p05_TxMulticastPkts)
	info "arrived: $((R2 - R1)), passed to the CPU: $((C2 - C1)), gap: $((R2 - R1 - C2 + C1))"
else
	info "ethtool or its counters not available, skipped"
fi

echo "== $FAILS FAIL, $WARNS WARN =="
if [ "$FAILS" -gt 0 ]; then
	echo "VERDICT: NO-GO for the patch as written. Send this output back."
elif [ "$WARNS" -gt 0 ]; then
	echo "VERDICT: GO, once the WARN lines have been looked at."
else
	echo "VERDICT: GO."
fi
echo "This cannot show whether traffic really flows over port 8. Only the new image can."
