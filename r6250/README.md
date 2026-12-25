# Netgear R6250 v1: pass STP frames through the switch

Notes, tools and test results for the R6250 used as a wired switch between
devices that run STP themselves, such as a mesh Wi-Fi system.

## Problem

The BCM53011 switch sends STP frames (BPDUs) to its management port, port 8.
The stock device tree uses port 5 as the CPU port and disables port 8, so the
frames are lost. Linux never sees them, the bridge cannot pass them on, and
the STP devices behind the switch cannot detect a loop through it.

## Fix

`target/linux/bcm53xx/patches-6.12/052-v7.5-ARM-dts-BCM5301X-use-gmac2-as-the-CPU-port.patch`
is the R6250 part of Linux commit 9e649e0daaa2 (merged for v7.5): port 8
becomes the CPU port, and gmac2 (eth2) gets its MAC address from NVRAM.

- The branch `r6250-gmac2-cpu-port` holds only this change, on openwrt-25.12.
- OpenWrt main does not have it as of 2026-12-25. Pull request
  openwrt/openwrt#25131 makes the same change there for 30 boards.
- On main (Linux 6.18) one hunk needs a refresh, because of
  `371-ARM-dts-broadcom-model-USB-VBUS-power-with-regulator.patch`.
- The follow-up commit 13d835fc (gmac0 next to gmac2) is not used. In Linux
  6.12, DSA would pick port 5 as the CPU port again.

## Upgrades

Attended Sysupgrade, owut and the official images do not have the fix. With
two links to the same STP network in the bridge, they bring the loop back.
Take one of the ports out of the bridge first, or make a new patched image.

## Making an image

Full build (not done yet): `cp configs/r6250.config .config`, then
`make defconfig` and `make`. The patch is applied automatically.

Device tree swap (used and tested): replace only the device tree in an image
for the same release.

1. Apply the patch to the kernel source of that release (`make
   target/linux/prepare`) and compile the device tree in that directory:

   ```sh
   D=arch/arm/boot/dts/broadcom
   cpp -nostdinc -I include -I $D -I arch/arm/boot/dts -undef -D__DTS__ \
     -x assembler-with-cpp $D/bcm4708-netgear-r6250.dts -o r6250.pp
   dtc -q -I dts -O dtb -i $D r6250.pp -o r6250.dtb
   ```

2. Run `swap-dtb.sh BASE.chk r6250.dtb IMAGEBUILDER_DIR OUT.chk`. It first
   repacks the image with its old device tree and stops if the result is not
   byte for byte the original.

## Flashing

There is no serial console on an unopened unit, so set up the safety net:

1. `precheck.sh` (read-only) checks that the hardware matches the patch.
2. `fallback/install.sh` stores a known good image on the router. If the
   router cannot reach its default gateway for 10 minutes on the first boot of
   the new image, `fallback/check.sh` saves the kernel log and flashes the good
   image back. It cannot help if the kernel does not boot.
3. Check and flash: `sysupgrade -T IMAGE`, then `sysupgrade IMAGE`. Do not cut
   the power for 30 minutes if the router stays away.
4. The patched image is running if `/sys/class/net/lan1` is on eth2
   (`ip link show lan1` prints `lan1@eth2`).

Remove the safety net afterwards:

```sh
rm -rf /etc/fallback /etc/uci-defaults/99-fallback
sed -i '/fallback/d' /etc/sysupgrade.conf
```

## Test results

Netgear R6250 v1 (BCM53011 rev 2), OpenWrt 25.12.7 with the device tree
swapped, on 2026-12-25:

- All ports are attached to eth2. lan1 and lan2 were in use; lan3, lan4 and wan
  had no link. MAC address, DHCP lease and settings are unchanged.
- `tcpdump -i lan1 ether dst 01:80:c2:00:00:00` shows every BPDU: 7 in 15 s on
  lan1, 8 in 15 s on lan2, at one per 2 s.
- `lan2test.sh` puts a second link to the same STP network (lan2) in the
  bridge for 120 s, with STP off on the router. BPDUs crossed in both
  directions. The kernel logged looped frames only right after link-up and
  none after that. The gateway answered every ping.
- lan2 is now in the bridge permanently, with no loop so far.

With STP off there is a short loop after link-up, until the next BPDU gets
through. In a simulation with network namespaces, STP on with a priority that
never wins (61440) avoided it. That was not tried on the router.

`packet-steering.sh` still tunes eth0, which is idle now. This only affects
performance.

`sides.sh` lists the devices behind lan1 and lan2, to see which way the
traffic goes.
