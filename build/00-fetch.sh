#!/bin/sh
#
# Fetch the official OpenBSD install ISO, verify it against the release SHA256,
# and create the raw disk the installer will write to.
#
# Environment:
#   RELEASE    OpenBSD release, default 8.0
#   ARCH       guest architecture, default amd64 (arm64 cannot boot on Azure)
#   MIRROR     mirror root, default https://cdn.openbsd.org/pub/OpenBSD
#   DISK_SIZE  raw disk size, default 6G
#
set -eu
cd "$(dirname "$0")/.."

RELEASE=${RELEASE:-8.0}
RELNUM=$(echo "$RELEASE" | tr -d '.')
ARCH=${ARCH:-amd64}
MIRROR=${MIRROR:-https://cdn.openbsd.org/pub/OpenBSD}
DISK_SIZE=${DISK_SIZE:-6G}

ISO=dl/install$RELNUM.iso
RAW=work/openbsd$RELNUM-$ARCH.raw

mkdir -p dl work

if [ ! -f "$ISO" ]; then
	echo "==> downloading $MIRROR/$RELEASE/$ARCH/install$RELNUM.iso"
	curl -fL --progress-bar -o "$ISO.part" "$MIRROR/$RELEASE/$ARCH/install$RELNUM.iso"
	mv "$ISO.part" "$ISO"
fi

echo "==> verifying sha256"
curl -fsL -o "dl/SHA256-$RELNUM-$ARCH" "$MIRROR/$RELEASE/$ARCH/SHA256"
want=$(sed -n "s/^SHA256 (install$RELNUM\.iso) = //p" "dl/SHA256-$RELNUM-$ARCH")
[ -n "$want" ] || {
	echo "no sha256 for install$RELNUM.iso in dl/SHA256-$RELNUM-$ARCH" >&2; exit 1
}
if command -v sha256sum >/dev/null 2>&1; then
	got=$(sha256sum "$ISO" | awk '{print $1}')
else
	got=$(shasum -a 256 "$ISO" | awk '{print $1}')
fi
if [ "$want" != "$got" ]; then
	echo "sha256 mismatch: expected $want, got $got" >&2
	exit 1
fi

if [ ! -f "$RAW" ]; then
	echo "==> creating $RAW ($DISK_SIZE)"
	qemu-img create -f raw "$RAW" "$DISK_SIZE"
else
	echo "==> reusing existing $RAW"
fi

echo "==> ok: $ISO, $RAW"
