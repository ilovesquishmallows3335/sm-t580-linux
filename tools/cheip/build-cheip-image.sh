#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Makes an image of Cheip OS (https://github.com/cheipstudio-cmyk/cheip-os) for the boot
# menu. Experimental.
#
#   sudo tools/cheip/build-cheip-image.sh PORT.img CHEIP-OS-SOURCE cheip.img [GB]
#
# PORT.img is an unpacked 64-bit image from the project's release "ports", for example
# oneplus-fajita.img. CHEIP-OS-SOURCE is a clone of the project: its port for the SM-T585,
# devices/samsung-gtaxllte, has the settings for this hardware.
# CHEIP_SHELL=cheip-shell-aarch64, from the release "shell-dev", puts in a shell with the Skia
# renderer. It is the fastest on this GPU, and the images do not always have it.
# Needs: simg2img (android-sdk-libsparse-utils), rsync, e2fsprogs, kmod, network, and a build
# of this project in out/. On a PC that is not arm64 also qemu-user-static with binfmt.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
IN=$1 SRC=$2 IMG=$3 GB=${4:-8}
MOD=$(echo "$ROOT"/out/data-linux/modules/*)
I=$ROOT/out/data-linux/installer
P=$SRC/devices/samsung-gtaxllte/pmaports/device-samsung-gtaxllte
[ -s "$MOD/t585-build" ] || { echo "run scripts/build.sh and build-release.sh first" >&2; exit 1; }
[ -s "$P/cheip-shell.env" ] || { echo "no SM-T585 port in $SRC" >&2; exit 1; }
W=$(mktemp -d "$(dirname "$(readlink -f "$IMG")")/.cheip.XXXX")
R=$W/new
clean() {
	for d in tmp dev sys proc; do umount "$R/$d" 2>/dev/null || true; done
	umount "$R" 2>/dev/null || true; umount "$W/old" 2>/dev/null || true
	# Never delete through a mount that is still there
	! grep -q " $W/" /proc/mounts || { echo "still mounted: $W" >&2; return; }
	rm -rf "$W"
}
trap clean EXIT
mkdir "$W/old" "$R"
if [ "$(head -c 4 "$IN" | od -An -tx4 | tr -d ' ')" = ed26ff3a ]; then
	simg2img "$IN" "$W/raw"; IN=$W/raw
fi
# The system is the last partition; without a table it is the whole file
off=$(python3 - "$IN" <<'E2'
import struct, sys
f = open(sys.argv[1], "rb")
for sector in (512, 4096):
    f.seek(sector); h = f.read(92)
    if h[:8] == b"EFI PART":
        lba, n, size = struct.unpack_from("<QII", h, 72)
        best = 0
        for i in range(n):
            f.seek(lba * sector + i * size); e = f.read(size)
            best = max(best, struct.unpack_from("<Q", e, 32)[0] * sector)
        print(best); break
else:
    print(0)
E2
)
mount -o "loop,ro,noload,offset=$off" "$IN" "$W/old"
[ -x "$W/old/usr/bin/cheip-shell" ] || { echo "$1 has no Cheip OS" >&2; exit 1; }

rm -f "$IMG"; truncate -s "${GB}G" "$IMG"
mkfs.ext4 -q -F -m 1 -L cheip "$IMG"
mount -o loop "$IMG" "$R"
echo "copying the system"
rsync -aHAX --numeric-ids --exclude '/usr/lib/modules/*' --exclude /lost+found "$W/old/" "$R/"

echo "removing the phone it was made for"
for d in proc sys dev; do mount --bind /$d "$R/$d"; done
mount -t tmpfs tmpfs "$R/tmp"
in_new() { chroot "$R" /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \
	http_proxy="${http_proxy:-${HTTP_PROXY:-}}" https_proxy="${https_proxy:-${HTTPS_PROXY:-}}" "$@"; }
# Its kernel is written to the boot partition at each update. This tablet's kernel is in the
# boot menu: no kernel package, and nothing that makes or writes a boot image
mkdir -p "$R/usr/share/deviceinfo"
info='deviceinfo_format_version="0"
deviceinfo_name="Samsung Galaxy Tab A 10.1 (2016) Wi-Fi"
deviceinfo_manufacturer="Samsung"
deviceinfo_codename="samsung-gtaxlwifi"
deviceinfo_arch="aarch64"
deviceinfo_generate_bootimg="false"
deviceinfo_flash_kernel_on_update="false"'
echo "$info" > "$R/etc/deviceinfo"
for f in "$(in_new sh -c 'readlink -f "$(command -v mkinitfs)"')" "$(in_new sh -c 'readlink -f "$(command -v boot-deploy)"')"; do
	[ -z "$f" ] || printf '#!/bin/sh\n# sm-t580-linux: the kernel comes from the boot menu\nexit 0\n' > "$R$f"
done
phone=$(in_new cat /etc/apk/world | grep -E '^(cheip-)?device-')
in_new apk del --no-network $phone postmarketos-mkinitfs > "$IMG.log" 2>&1 || grep -q 'packages$' "$IMG.log" ||
	{ tail -n 20 "$IMG.log" >&2; exit 1; }
! in_new apk info 2>/dev/null | grep -E '^(linux-postmarketos|(cheip-)?device-(oneplus|xiaomi|lg|samsung|google)|qbootctl)' ||
	{ echo "parts of the phone are still there" >&2; exit 1; }
mkdir -p "$R/usr/share/deviceinfo"   # went with the package
echo "$info" > "$R/usr/share/deviceinfo/deviceinfo"

echo "adding packages"
A=http://dl-cdn.alpinelinux.org/alpine/edge
mv "$R/etc/resolv.conf" "$R/etc/resolv.conf.cheip" 2>/dev/null || true
cp /etc/resolv.conf "$R/etc/resolv.conf"
in_new apk add --repositories-file /dev/null -X $A/main -X $A/community \
	alsa-utils linux-firmware-qca >> "$IMG.log" 2>&1 || { tail -n 20 "$IMG.log" >&2; exit 1; }
rm -f "$R/etc/resolv.conf"; mv "$R/etc/resolv.conf.cheip" "$R/etc/resolv.conf" 2>/dev/null || true
rm -rf "$R"/var/cache/apk/*
umount "$R/tmp" "$R/dev" "$R/sys" "$R/proc"

echo "adding the parts for the tablet"
K=${MOD##*/}
mkdir -p "$R/usr/lib/modules" "$R/usr/lib/firmware" "$R/var/lib/cheip"
cp -r "$MOD" "$R/usr/lib/modules/$K"
depmod -b "$R" "$K"
cp -r "$I/firmware/ath10k" "$R/usr/lib/firmware/"
put() { install -D -m "$1" "$2" "$R/$3"; }
put 644 "$P/cheip-shell.env" var/lib/cheip/shell.env
[ -z "${CHEIP_SHELL:-}" ] || put 755 "$CHEIP_SHELL" usr/bin/cheip-shell
grep -aq Skia "$R/usr/bin/cheip-shell" || echo "note: this shell has no Skia renderer, see CHEIP_SHELL above"
put 644 "$P/60-gtaxl-audio.conf" etc/alsa/conf.d/60-gtaxl-audio.conf
put 644 "$P/gtaxl-wifi-mac.conf" etc/NetworkManager/conf.d/gtaxl-wifi-mac.conf
put 644 "$P/90-gtaxl-mfc.rules" usr/lib/udev/rules.d/90-gtaxl-mfc.rules
put 755 "$I/files/common/usr/local/bin/gtaxllte-audio-init.sh" usr/local/bin/gtaxllte-audio-init.sh
put 755 "$ROOT/tools/cheip/t580-cheip.initd" etc/init.d/t580-cheip
# Not taken from that port: gtaxl-memory puts homes and 3 GB of swap on USERDATA, where the
# files of the boot menu are. gtaxl-cpufreq overclocks. gtaxl-offcharge and gtaxl-macs are
# the work of the boot menu here
echo performance > "$R/var/lib/cheip/governor"
echo 2560 > "$R/var/lib/cheip/zram-min"
touch "$R/var/lib/cheip/gpu-ui-off"
# The root is a file: there is no partition to grow
touch "$R/var/lib/cheip/grown"
# The project's developers can log in as root over USB with their key. Off, and no SSH
touch "$R/var/lib/cheip/remote-off"
rm -f "$R"/etc/runlevels/*/sshd "$R"/etc/runlevels/*/dropbear
rl() { ln -sf "/etc/init.d/$1" "$R/etc/runlevels/$2/$1"; }
rl t580-cheip default
[ ! -e "$R/etc/init.d/cheip-shell" ] || for s in dbus networkmanager bluetooth cheip-shell cheip-usb cheip-bootcheck; do
	[ ! -e "$R/etc/init.d/$s" ] || rl $s default
done
# What the phone's packages left behind, and services for its modem
for l in "$R"/etc/runlevels/*/*; do
	case ${l##*/} in rmtfs | tqftpserv | modem*) rm -f "$l" ;; esac
	[ -e "$R/etc/init.d/${l##*/}" ] || rm -f "$l"
done
echo "# Mounted by the boot menu" > "$R/etc/fstab"
echo cheip-t580 > "$R/etc/hostname"
df -h "$R" | tail -1
umount "$R"
e2fsck -fp "$IMG" >/dev/null || [ $? = 1 ]
echo "done: $IMG   User cheip, password 147147"
