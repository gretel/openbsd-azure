#!/bin/sh
#
# Rebuild the install ISO with a serial console.
#
# The official media talks to a VGA console, and the amd64 boot loader only
# reads /etc/boot.conf from the boot device.  Adding two lines there is the only
# supported way to get the installer onto COM1, which is also the console Azure
# gives you in the serial log and through the serial console feature.
#
# The ISO has to be rebuilt with the same mkhybrid parameters OpenBSD uses in
# src/distrib/amd64/iso/Makefile: naive copies (xorriso -indev/-outdev) move the
# El Torito boot image and cdbr then fails with "Can't find /cdboot".
#
# Environment:
#   RELEASE  OpenBSD release, default 8.0
#   ARCH     guest architecture, default amd64
#
set -eu
cd "$(dirname "$0")/.."

RELEASE=${RELEASE:-8.0}
RELNUM=$(echo "$RELEASE" | tr -d '.')
ARCH=${ARCH:-amd64}

SRC=dl/install$RELNUM.iso
OUT=work/install$RELNUM-$ARCH-serial.iso

if ! command -v xorriso >/dev/null 2>&1; then
	echo "xorriso not found: brew install xorriso" >&2
	exit 1
fi

[ -f "$SRC" ] || {
	echo "$SRC missing: run build/00-fetch.sh" >&2; exit 1
}

echo "==> extracting $SRC"
rm -rf work/iso
mkdir -p work/iso
bsdtar -xf "$SRC" -C work/iso

echo "==> patching etc/boot.conf for COM1"
cat >work/iso/etc/boot.conf <<EOF
set image /$RELEASE/$ARCH/bsd.rd
stty com0 115200
set tty com0
EOF
cat work/iso/etc/boot.conf

echo "==> rebuilding $OUT"
rm -f "$OUT"
xorriso -as mkisofs -o "$OUT" \
	-R -T -L -l -d -D \
	-A "OpenBSD $RELEASE $ARCH Install CD (serial console)" \
	-P "Copyright (c) $(date +%Y) Theo de Raadt, The OpenBSD project" \
	-p "Theo de Raadt <deraadt@openbsd.org>" \
	-V "OpenBSD/$ARCH   $RELEASE Install CD" \
	-b "$RELEASE/$ARCH/cdbr" -c "$RELEASE/$ARCH/boot.catalog" \
	-no-emul-boot -boot-load-size 4 \
	-eltorito-alt-boot -e "$RELEASE/$ARCH/eficdboot" \
	-no-emul-boot -boot-load-size 700 \
	work/iso

ls -l "$OUT"
