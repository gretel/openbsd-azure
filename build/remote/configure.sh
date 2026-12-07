#!/bin/sh
#
# Post-install configuration for the OpenBSD 8.0 Azure image.
#
# Runs as root inside the freshly installed guest, driven over the serial
# console by build/03-configure.expect.  Re-running is only possible on an install
# that was configured part-way: once this script finishes, root is locked and the
# build account is gone, so there is no way back in.
#
# Environment:
#   MIRROR       OpenBSD package mirror (written to /etc/installurl)
#   WAAGENT_TAG  WALinuxAgent git tag to install
#   BUILD_USER   build account to remove; must match the installer's user
#
# All three are set on the command line by build/03-configure.expect, since this
# shell cannot inherit the host's environment over the serial console.
#
set -eu

MIRROR=${MIRROR:-https://cdn.openbsd.org/pub/OpenBSD}
WAAGENT_TAG=${WAAGENT_TAG:-v2.16.0.2}
BUILD_USER=${BUILD_USER:-azurebuild}

say() {
	printf '\n=== %s ===\n' "$*"
}

say "package mirror"
echo "$MIRROR" >/etc/installurl

# OpenBSD 8.0 does not ship /etc/doas.conf (only /etc/examples/doas.conf), so
# "doas" fails with "doas is not enabled" until it is copied into place.  Azure
# users are expected to use it in place of the locked root account.
say "doas"
if [ ! -f /etc/doas.conf ]; then
	cp /etc/examples/doas.conf /etc/doas.conf
fi
chmod 0600 /etc/doas.conf
cat /etc/doas.conf

# syspatch belongs on a booted system, not in the installer's ramdisk: it relinks
# the kernel against the running kernel's build directory, which inside the
# installer is RAMDISK_CD, so patches apply but never register (the kernel patch
# stays in syspatch -c forever).  install.sub takes the same view - it only leaves
# a "Run syspatch(8) to install: ..." reminder on first boot.  Here the patches
# register properly, the relink succeeds, and the kernel they produce is loaded by
# the next boot, which is Azure's first.
say "syspatch"
# rc relinks the kernel in the background on every boot, and syspatch refuses to
# run while that is happening ("cannot apply patches while reorder_kernel is
# running").  The predicate is the one syspatch itself uses, so it matches the
# relink process and not this script's own command line.
i=0
while pgrep -U 0 -qxf '/bin/ksh .*reorder_kernel$'; do
	i=$((i + 1))
	if [ "$i" -gt 600 ]; then
		echo "reorder_kernel still running after 10 minutes" >&2
		exit 1
	fi
	sleep 1
done
rc=0
syspatch || rc=$?
if [ "$rc" -gt 2 ]; then
	echo "syspatch failed (exit $rc)" >&2
	exit 1
fi
pending=$(syspatch -c)
if [ -n "$pending" ]; then
	echo "patches left pending:" >&2
	echo "$pending" >&2
	exit 1
fi
echo "applied patches: $(syspatch -l | wc -l | tr -d ' ')"

# python3 comes in as a dependency of py3-setuptools; py3-distro and py3-passlib
# are what WALinuxAgent needs on Python >= 3.13 (the crypt module is gone, so
# passlib does the password hashing).
say "packages"
# bash is not needed by the base system, but Azure's Run Command and
# CustomScript extensions exec it: without it a VM with a broken image cannot be
# inspected at all (no root login, no serial console in CI).
# A dropped connection mid-download leaves a partial-<pkg> registration behind,
# and every later attempt then dies with "internal conflict between <pkg> and
# partial-<pkg>" - a misleading error that needs a manual pkg_delete.  Clear
# those and try again; cdn.openbsd.org does drop connections.
try=0
while :; do
	try=$((try + 1))
	rc=0
	pkg_add py3-setuptools py3-distro py3-passlib git bash || rc=$?
	if [ "$rc" -eq 0 ]; then
		break
	fi
	if [ "$try" -ge 3 ]; then
		echo "pkg_add failed (exit $rc) after $try attempts" >&2
		exit 1
	fi
	echo "pkg_add failed (exit $rc), clearing partials and retrying ($try/3)" >&2
	pkg_info -q -a | while read -r p; do
		case "$p" in
		partial-*) pkg_delete "$p" ;;
		esac
	done
done
python3 -V

# Azure's Run Command and CustomScript handlers exec "env bash" / "env python3",
# and the PATH they inherit does not include /usr/local/bin where pkg_add puts
# them.  Base-system paths make the handlers usable, which is the only way into a
# VM whose image cannot accept a login.  (Run Command also ships a Linux binary,
# so it fails with Exec format error regardless.)
ln -sf /usr/local/bin/bash /usr/bin/bash
ln -sf /usr/local/bin/python3 /usr/bin/python3

say "walinuxagent $WAAGENT_TAG"
cd /tmp
rm -rf WALinuxAgent
git clone --quiet --depth 1 --branch "$WAAGENT_TAG" https://github.com/Azure/WALinuxAgent
cd WALinuxAgent
# setup.py installs /usr/local/sbin/waagent, /etc/waagent.conf, /etc/rc.d/waagent
# and the man page, picking the OpenBSD layout from platform.system().
python3 setup.py install

# Upstream's OpenBSD rc script cannot be used as shipped:
#   - it has a /bin/sh shebang, and rc.subr rejects anything but /bin/ksh
#   - it starts the agent with python2.7, which does not exist on 8.0
#   - its pexp does not match the running process, and rc.subr's default check
#     is "pgrep -xf" against the whole command line, so "rcctl check waagent"
#     reports failed even while the agent is serving goal states
# The agent's own shebang is "#!/usr/bin/env python" for the same reason.
cat >/etc/rc.d/waagent <<'RC'
#!/bin/ksh

daemon="python3 /usr/local/sbin/waagent -start"

. /etc/rc.d/rc.subr

pexp="python3 /usr/local/sbin/waagent -daemon"
rc_reload=NO

# pgrep -xf against pexp does not match: the agent appends its interpreter
# version to the process title.  Match the argument list instead.
rc_check() {
	pgrep -q -f -- "waagent -daemon"
}

rc_cmd $1
RC
chmod 0555 /etc/rc.d/waagent
cat /etc/rc.d/waagent

sed '1s|.*|#!/usr/local/bin/python3|' /usr/local/sbin/waagent >/tmp/waagent.bin
mv /tmp/waagent.bin /usr/local/sbin/waagent
chmod 0555 /usr/local/sbin/waagent

# config/openbsd/waagent.conf points at /usr/local/bin/eopenssl, which does not
# exist in ports (and is not needed; LibreSSL's req(1) handles the transport
# certificate just fine).  Point it at the base system openssl instead.
if grep -q '^OS\.OpensslPath=' /etc/waagent.conf; then
	sed 's|^OS\.OpensslPath=.*|OS.OpensslPath=/usr/bin/openssl|' /etc/waagent.conf >/tmp/waagent.conf
	mv /tmp/waagent.conf /etc/waagent.conf
fi

rcctl enable waagent

# Endpoint discovery: waagent looks for the wire server address in
# /var/db/dhclient.leases.<if> (option 245).  OpenBSD 8.0 replaced dhclient with
# dhcpleased, whose lease file has a different path and format, so the agent
# falls back to a raw-socket DHCP probe, which times out (seen in the Azure
# serial log as "Failed to send DHCP request: [DhcpError] timed out") and leaves
# provisioning at "Creating".  On public Azure the wire server is always
# 168.63.129.16, so skip discovery entirely.
if ! grep -q '^Protocol\.EndpointDiscovery=' /etc/waagent.conf; then
	echo 'Protocol.EndpointDiscovery=n' >>/etc/waagent.conf
fi

# Keep the agent's own log on COM1 as well, which is what Azure's serial log and
# boot diagnostics capture.
if ! grep -q '^Logs\.Console=' /etc/waagent.conf; then
	echo 'Logs.Console=y' >>/etc/waagent.conf
fi
grep -E '^(Protocol\.EndpointDiscovery|Logs\.Console|OS\.OpensslPath|Provisioning\.Agent)=' /etc/waagent.conf

# Azure attaches the NIC as Hyper-V NetVSC (hvn0).  vio0 stays DHCP so the same
# image can still be booted under QEMU for verification.
say "network"
echo dhcp >/etc/hostname.hvn0

say "serial console"
cat /etc/boot.conf

# The installer writes DUID-based fstab entries, which is what makes this image
# survive Azure presenting the OS disk on a different controller (IDE vs
# StorVSC) than QEMU's virtio.  Print it so the transcript proves it.
say "fstab (DUID based)"
cat /etc/fstab

# Host keys are regenerated on first boot (Provisioning.RegenerateSshHostKeyPair=y
# in /etc/waagent.conf); shipping the build-time keys would mean every VM made
# from this image shares them.
say "ssh host keys"
rm -f /etc/ssh/ssh_host_*

say "cleanup"
# Leave the removed source tree before deleting it: waagent calls os.getcwd().
cd /
pkg_delete git || true
userdel _gitdaemon 2>/dev/null || true
groupdel _gitdaemon 2>/dev/null || true
rm -rf /tmp/WALinuxAgent
rm -f /root/.history /home/*/.history

say "deprovision"
waagent -deprovision+user -force

# waagent only removes the user it provisioned, and this image was never
# provisioned, so it reports "ovf-env.xml is not found. Skip delete user".
# Remove the build account by hand (the home directory lives on /home).
say "remove build account $BUILD_USER"
userdel "$BUILD_USER" || true
# ${BUILD_USER:?} so an empty value can never turn this into "rm -rf /home".
rm -rf "/home/${BUILD_USER:?}"

say "lock root"
usermod -p '*' root

# Nothing below may leave a way into the image: these are the three ways this
# script has to generalise it, so fail the build rather than ship a VHD that
# keeps a known password (work/.creds), shared host keys, or a live account.
say "verify"
if id "$BUILD_USER" >/dev/null 2>&1; then
	echo "build account $BUILD_USER still exists in the image" >&2
	exit 1
fi
if ls /etc/ssh/ssh_host_* >/dev/null 2>&1; then
	echo "build-time ssh host keys still present in the image" >&2
	exit 1
fi
if [ "$(awk -F: '$1 == "root" { print $2 }' /etc/master.passwd)" != "*" ]; then
	echo "root password is not locked" >&2
	exit 1
fi

say "done"
sync
# shutdown(8) writes /etc/nologin and OpenBSD's rc does not remove it, so the
# image comes up refusing every non-root login: sshd accepts the key
# ("Server accepts key") and then answers "Permission denied (publickey)" for the
# session.  rc.local runs on every boot, so this can never be stale.
printf 'rm -f /etc/nologin\n' >>/etc/rc.local
chmod 0755 /etc/rc.local
echo CONFIGURE_OK
# Let the serial line flush CONFIGURE_OK before the console disappears.
sleep 1
shutdown -p now
