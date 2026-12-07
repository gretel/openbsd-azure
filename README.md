# OpenBSD 8.0 on Azure

<img align="right" width="140" src="assets/blowfishonbike.gif" alt="OpenBSD blowfish on a bicycle">

This builds a disk image Azure will boot from, starting at the stock OpenBSD 8.0
install ISO. QEMU runs the installer on your Mac and two expect scripts answer
its questions over a serial port, so the build needs no clicking. Deploying the
result is one `tofu apply`.

Only amd64: OpenBSD's arm64 port has no Hyper-V drivers, so an arm64 image will
not boot on Azure.

## Build

```sh
brew install qemu xorriso tofu
make                        # ~15 min, ~1.5 GB of downloads
```

Output in `work/`:

| File | |
|---|---|
| `OpenBSD-8.0-amd64.vhd` | fixed VHD, the file you upload to Azure |
| `openbsd80-amd64.raw` | raw disk, boots under QEMU |
| `install80-amd64-serial.iso` | install media with a COM1 console |
| `install.log`, `configure.log` | serial logs of the install and configure stages |

`make` runs `fetch iso install configure image`. Each stage uses the previous
stage's file and checks that it is there; any stage can also run on its own.
`RELEASE`, `ARCH`, `MIRROR` and `DISK_SIZE` override the defaults, e.g.
`make MIRROR=https://openbsd.as250.net/pub/OpenBSD`. `make lint` runs shellcheck
and `shfmt -d`; `make clean` trashes `work/` and `dl/`.

Two steps look odd and are not: the ISO is rebuilt so `/etc/boot.conf` says
`stty com0 115200` and `set tty com0`, which is the only supported way to put
the amd64 installer on a serial console; and the installer is answered by
expect scripts rather than `autoinstall(8)`, so the build runs over the same
serial console Azure gives you.

Run the image without Azure:

```sh
qemu-system-x86_64 -machine q35 -accel tcg -cpu max -smp 4 -m 2048 \
  -drive file=work/openbsd80-amd64.raw,if=virtio -serial mon:stdio -nographic
```

## Deploy

```sh
az login
make deploy                 # uploads the VHD as a page blob, creates disk, image, VM
ssh azureuser@$(tofu -chdir=tofu output -raw public_ip)
make teardown               # tofu destroy, removes everything
```

Defaults live in `tofu/variables.tf`: `swedencentral`, `Standard_B2ats_v2`,
`azureuser`, `~/.ssh/id_ed25519.pub`, TCP/22 open to `*`. Narrow the last one
before leaving a VM running:

```sh
make deploy TOFU_VARS='-var ssh_source_address=203.0.113.7/32'
```

Disk and image names embed the VHD's MD5, so a rebuilt VHD replaces disk, image
and VM instead of silently reusing them.

## Guest image

`build/remote/configure.sh` runs as root in the installed system and turns it
into an image Azure can use:

* `syspatch` on the booted system, never in the installer's ramdisk, where
  patches apply but never register. Pending patches afterwards fail the build;
  the relinked kernel is loaded by Azure's first boot.
* `/etc/doas.conf` from `/etc/examples/doas.conf` — 8.0 ships only the example.
* `pkg_add py3-setuptools py3-distro py3-passlib git bash`, with `bash` and
  `python3` symlinked into `/usr/bin` for Azure's extension handlers.
* WALinuxAgent `v2.16.0.2` with a ksh rc script, a `python3` shebang,
  `OS.OpensslPath=/usr/bin/openssl`, `Logs.Console=y` and
  `Protocol.EndpointDiscovery=n`; without the last one provisioning stops at
  `Creating`.
* `dhcp` in `/etc/hostname.hvn0`, host keys deleted, build account removed, root
  locked, and `rm -f /etc/nologin` in `/etc/rc.local` — a stale nologin makes sshd
  accept a key and then refuse the session.

## Constraints

* Gen1 (MBR/BIOS) only.
* No X (`-game* -x*`): 6 GiB disk, ~800 MB used.
* Patches and packages are frozen at build time, as `pkg_add -u` never runs.
* The NSG is the only packet filter; stock `pf.conf` permits everything.
* No rescue path: no recovery partition, no `bsd.rd` on disk, no Run Command, so
  a bad `pf.conf` or `hostname.hvn0` is a rebuild.
* The ISO is checked against the mirror's `SHA256`, not against `SHA256.sig`.

## Contributing

Run `make lint` before sending a patch. A change to the guest scripts is only
proven by a full `make install configure`. ISC licensed, see [LICENSE](LICENSE).

Artwork: [blowfishonbike-s.gif](https://www.openbsd.org/images/blowfishonbike-s.gif)
© OpenBSD, downscaled to 140 px so that GitHub can proxy it.
