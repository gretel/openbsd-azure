#!/bin/sh
#
# Boot the installed image and configure it (build/03-configure.expect).
#
# The guest pulls build/remote/configure.sh from the host over the slirp gateway,
# so the console only has to carry two short commands.
#
set -eu
cd "$(dirname "$0")/.."

RELEASE=${RELEASE:-8.0}
RELNUM=$(echo "$RELEASE" | tr -d '.')
ARCH=${ARCH:-amd64}
HTTP_PORT=${HTTP_PORT:-8099}
# The guest cannot see this shell's environment, so these are forwarded as
# assignments on the configure.sh command line by build/03-configure.expect.
MIRROR=${MIRROR:-https://cdn.openbsd.org/pub/OpenBSD}
WAAGENT_TAG=${WAAGENT_TAG:-v2.16.0.2}
BUILD_USER=${BUILD_USER:-azurebuild}

[ -f work/.creds ] || {
	echo "work/.creds missing: run build/02-install.sh first" >&2; exit 1
}
# shellcheck disable=SC1091
. work/.creds

mkdir -p work
ROOT=$(pwd)
cd build/remote
python3 -u -m http.server "$HTTP_PORT" --bind 127.0.0.1 >"$ROOT/work/http.log" 2>&1 &
HTTP_PID=$!
cd "$ROOT"

cleanup() {
	kill "$HTTP_PID" 2>/dev/null || true
}
trap cleanup EXIT INT TERM

# Wait for the file server to be listening.  python prints its "Serving HTTP"
# banner after bind(2) succeeds, so that line is the completion signal; polling
# the port instead races the interpreter's ~100ms start-up, and curl's exit
# status is not trustworthy for this on macOS (a 404 exits 0).  -u above is
# load-bearing: python block-buffers stdout into a file, so without it the
# banner would sit in a 4 kB buffer and never reach the log.
i=0
until grep -q 'Serving HTTP on' work/http.log 2>/dev/null; do
	if ! kill -0 "$HTTP_PID" 2>/dev/null; then
		echo "http server on port $HTTP_PORT died:" >&2
		cat work/http.log >&2
		exit 1
	fi
	i=$((i + 1))
	if [ "$i" -gt 20000 ]; then
		echo "http server on port $HTTP_PORT never listened (work/http.log)" >&2
		exit 1
	fi
done

DISK="$(pwd)/work/openbsd$RELNUM-$ARCH.raw" \
	CONFIG_LOG="$(pwd)/work/configure.log" \
	HTTP_PORT="$HTTP_PORT" \
	MIRROR="$MIRROR" \
	WAAGENT_TAG="$WAAGENT_TAG" \
	ROOTPW="$ROOTPW" \
	BUILDPW="$BUILDPW" \
	BUILD_USER="$BUILD_USER" \
	SMP=${SMP:-4} \
	MEM=${MEM:-2048} \
	expect build/03-configure.expect
