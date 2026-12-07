#!/bin/sh
#
# Run the unattended installer (build/02-install.expect) against the raw disk.
#
# Creates work/.creds with throw-away root/build passwords on first run.  Those
# passwords only exist inside the build VM: the root account is locked and the
# build account is deleted by waagent -deprovision+user before the VHD is made.
#
set -eu
cd "$(dirname "$0")/.."

RELEASE=${RELEASE:-8.0}
RELNUM=$(echo "$RELEASE" | tr -d '.')
ARCH=${ARCH:-amd64}

mkdir -p work
if [ ! -f work/.creds ]; then
	printf 'ROOTPW=%s\nBUILDPW=%s\n' \
		"$(openssl rand -base64 12)" "$(openssl rand -base64 12)" >work/.creds
	chmod 600 work/.creds
fi
# shellcheck disable=SC1091
. work/.creds

# Exclude X and games: an Azure guest needs neither.  The installer matches these
# patterns as globs against the full set file names (install.sub select_sets does
# [[ $_f == $resp ]] with noglob), which is why they carry wildcards.
# The assignments below are all prefixes of the expect command, so a comment
# cannot live between them.
DISK="$(pwd)/work/openbsd$RELNUM-$ARCH.raw" \
	ISO="$(pwd)/work/install$RELNUM-$ARCH-serial.iso" \
	INSTALL_LOG="$(pwd)/work/install.log" \
	GUEST_HOST=${GUEST_HOST:-openbsd80} \
	SETS="${SETS:--game* -x*}" \
	SMP=${SMP:-4} \
	MEM=${MEM:-2048} \
	ROOTPW="$ROOTPW" \
	BUILDPW="$BUILDPW" \
	expect build/02-install.expect
