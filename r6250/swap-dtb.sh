#!/bin/bash
# Replace the device tree in a Netgear R6250 .chk image and keep everything
# else (kernel, packages, root filesystem) byte for byte the same.
#
# Usage: swap-dtb.sh BASE.chk NEW.dtb IMAGEBUILDER_DIR OUT.chk
#
# BASE.chk is an image for the same OpenWrt release as NEW.dtb and the
# ImageBuilder, e.g. from firmware-selector.openwrt.org.
set -e

[ $# = 4 ] || { sed -n '5,8s/^# \?//p' "$0"; exit 1; }
base=$1 dtb=$2 bin=$3/staging_dir/host/bin out=$4
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT

# CHK header | TRX header (28 bytes) + LZMA(zImage + DTB) up to 4 MiB | UBI
python3 -I - "$base" "$tmp" <<'EOF'
import lzma, struct, sys

data = open(sys.argv[1], "rb").read()
assert data[:4] == b"*#$^", "not a CHK image"
trx = data[struct.unpack(">I", data[4:8])[0]:]
magic, _, _, _, _, kernel, rootfs = struct.unpack("<4sIIHHII", trx[:24])
assert magic == b"HDR0" and rootfs == 0x400000, "unexpected TRX layout"

raw = lzma.LZMADecompressor().decompress(trx[kernel:rootfs])
start, end = struct.unpack("<II", raw[0x28:0x30])
assert raw[end - start:][:4] == b"\xd0\x0d\xfe\xed", "no appended DTB"
open(sys.argv[2] + "/zImage", "wb").write(raw[:end - start])
open(sys.argv[2] + "/old.dtb", "wb").write(raw[end - start:])
open(sys.argv[2] + "/rootfs", "wb").write(trx[rootfs:])
EOF

pack() { # DTB OUT
	cat "$tmp/zImage" "$1" > "$tmp/kernel"
	"$bin/lzma" e "$tmp/kernel" -d16 "$tmp/kernel.lzma" > /dev/null 2>&1
	"$bin/otrx" create "$tmp/trx" -f "$tmp/kernel.lzma" -a 0x20000 -b 0x400000 \
		-f "$tmp/rootfs" -a 0x20000 > /dev/null
	"$bin/mkchkimg" -o "$2" -k "$tmp/trx" -b U12H245T00_NETGEAR -r 1 > /dev/null 2>&1
}

# Repacking with the old DTB has to give back the original image.
pack "$tmp/old.dtb" "$tmp/control.chk"
cmp "$base" "$tmp/control.chk" || { echo "repacking is not exact, stopping"; exit 1; }

pack "$dtb" "$out"
sha256sum "$out"
