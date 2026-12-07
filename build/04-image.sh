#!/bin/sh
#
# Convert the installed raw image into a fixed-size VHD, which is the only
# format Azure accepts for uploaded OS disks.
#
# Notes:
#   - VHDX and dynamic VHDs are rejected ("unsupported format"), so subformat=fixed.
#   - qemu's vpc writer normally rounds the virtual size down to a CHS geometry;
#     force_size=on keeps the size the guest actually used.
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

RAW=work/openbsd$RELNUM-$ARCH.raw
VHD=work/OpenBSD-$RELEASE-$ARCH.vhd

[ -f "$RAW" ] || {
	echo "$RAW missing: run build/02-install.sh" >&2; exit 1
}

echo "==> converting $RAW -> $VHD (fixed VHD)"
rm -f "$VHD"
qemu-img convert -f raw -O vpc -o subformat=fixed,force_size=on "$RAW" "$VHD"

echo "==> inspecting"
qemu-img info -f vpc "$VHD"

# A fixed VHD is [data][512 byte footer], so the file is either exactly the
# virtual size or 512 bytes longer, and the footer must be a fixed-disk footer.
python3 - "$VHD" <<'PY'
import os, struct, sys
p = sys.argv[1]
size = os.path.getsize(p)
with open(p, 'rb') as f:
    f.seek(-512, os.SEEK_END)
    footer = f.read(512)
assert footer[:8] == b'conectix', "missing VHD footer"
virt = struct.unpack('>Q', footer[48:56])[0]
disk_type = struct.unpack('>I', footer[60:64])[0]
print("file size  : %d bytes (%.2f GiB)" % (size, size / 2**30))
print("virtual    : %d bytes (%.2f GiB)" % (virt, virt / 2**30))
print("disk type  : %d (%s)" % (disk_type, {2: 'fixed', 3: 'dynamic'}.get(disk_type, '?')))
assert disk_type == 2, "VHD is not fixed"
assert size - virt in (0, 512), "unexpected padding: %d bytes" % (size - virt)
print("ok: fixed VHD, footer sane")
PY
