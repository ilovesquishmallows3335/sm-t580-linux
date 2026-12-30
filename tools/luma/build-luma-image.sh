#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Makes an image of Luma (https://simplyluma.com) for the boot menu. Experimental.
#
#   sudo tools/luma/build-luma-image.sh luma-...-aarch64-disk.sparse luma.img [GB]
#
# On a PC that is not arm64 it also needs qemu-user-static with binfmt.
# Needs: simg2img (android-sdk-libsparse-utils), rsync, e2fsprogs, ostree, zstd, and a build of
# this project in out/. Luma's system is an ostree tree that wants its own boot image.
# This copies the tree into a plain file system, so the normal boot image starts it.
# The price: Luma's updater and rollback do not work, and Android apps do not either.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
IN=$1 IMG=$2 GB=${3:-10}
MOD=$(echo "$ROOT"/out/data-linux/modules/*)
[ -s "$MOD/t585-build" ] || { echo "run scripts/build.sh and build-release.sh first" >&2; exit 1; }
W=$(mktemp -d "$(dirname "$(readlink -f "$IMG")")/.luma.XXXX")
clean() {
	for d in tmp run dev sys proc; do umount "$W/new/$d" 2>/dev/null || true; done
	umount "$W/new" 2>/dev/null || true; umount "$W/old" 2>/dev/null || true
	# Never delete through a mount that is still there
	! grep -q " $W/" /proc/mounts || { echo "still mounted: $W" >&2; return; }
	rm -rf "$W"
}
trap clean EXIT
mkdir "$W/old" "$W/new"

if [ "$(head -c 4 "$IN" | od -An -tx4 | tr -d ' ')" = ed26ff3a ]; then
	simg2img "$IN" "$W/disk"
	# The table has sectors of 4096 bytes; find LumaRoot by its file system
	set -- $(python3 - "$W/disk" <<-'P'
	import struct, sys
	f = open(sys.argv[1], "rb"); f.seek(4096); h = f.read(92)
	assert h[:8] == b"EFI PART", "no partition table with 4096-byte sectors"
	lba, n, size = struct.unpack_from("<QII", h, 72)
	for i in range(n):
	    f.seek(lba * 4096 + i * size); e = f.read(size)
	    if e[56:128].decode("utf-16le").rstrip("\0") == "LumaRoot":
	        a, b = struct.unpack_from("<QQ", e, 32); print(a, b - a + 1)
	P
	)
	[ $# = 2 ] || { echo "no LumaRoot in $IN" >&2; exit 1; }
	mount -o "loop,ro,noload,offset=$(($1 * 4096)),sizelimit=$(($2 * 4096))" "$W/disk" "$W/old"
else
	mount -o loop,ro,noload "$IN" "$W/old"
fi
S=$(echo "$W"/old/ostree/deploy/*/deploy/*.0)
V=${S%/deploy/*}/var
[ -x "$S/usr/lib/systemd/systemd" ] || { echo "no system in $IN" >&2; exit 1; }

rm -f "$IMG"; truncate -s "${GB}G" "$IMG"
mkfs.ext4 -q -F -m 1 -L luma "$IMG"
mount -o loop "$IMG" "$W/new"
R=$W/new
echo "copying the system"
# Left out: Fedora's kernel, and firmware of computers and phones
rsync -aHAX --numeric-ids \
	--exclude '/usr/lib/modules/*' --exclude '/usr/lib/firmware/*' --exclude /ostree \
	--exclude '/var/*' "$S/" "$R/"
rsync -aHAX --numeric-ids "$S/var/" "$R/var/"
rsync -aHAX --numeric-ids "$V/" "$R/var/"
rm -f "$R/var/.ostree-selabeled"
for f in regulatory.db regulatory.db.p7s LICENSE.QualcommAtheros_ath10k; do
	cp -a "$S/usr/lib/firmware/$f"* "$R/usr/lib/firmware/" 2>/dev/null || true
done

# Luma's own apps are signed bundles in the ostree repository, and Luma installs them at the
# first start. That needs more memory than the tablet has, so its installer runs here. It
# asks systemctl for helpers whose work is done already.
echo "installing Luma's apps (this takes some minutes)"
rm "$R/usr/local"; mv "$R/var/usrlocal" "$R/usr/local"; ln -s ../usr/local "$R/var/usrlocal"
ref=$(ostree --repo="$W/old/ostree/repo" refs | grep '/app-baseline/' | head -n 1)
A=$R/var/lib/luma/app-baseline
mkdir -p "$A"; chmod 700 "$A"
ostree --repo="$W/old/ostree/repo" checkout --subpath=/usr/share/luma/app-baseline "$ref" "$A/bundles"
chown -R 0:0 "$A"
for d in proc sys dev; do mount --bind /$d "$R/$d"; done
mount -t tmpfs tmpfs "$R/run"; mount -t tmpfs tmpfs "$R/tmp"
mkdir "$R/tmp/b"; printf '#!/bin/sh\nexit 0\n' > "$R/tmp/b/systemctl"; chmod 755 "$R/tmp/b/systemctl"
chroot "$R" /usr/bin/env -i PATH=/tmp/b:/usr/bin:/usr/sbin HOME=/root LANG=C.UTF-8 \
	/usr/bin/python3 -B /usr/libexec/luma-app-baseline > "$IMG.apps.log" 2>&1 ||
	{ tail -n 20 "$IMG.apps.log" >&2; exit 1; }
[ -s "$A/installed-v1.json" ] || { echo "the apps were not installed, see $IMG.apps.log" >&2; exit 1; }
rm -rf "$A/bundles"
# 1 GB of translations. Apps stay in English; flatpak can bring them back
in_new() { chroot "$R" /usr/bin/env -i PATH=/tmp/b:/usr/bin:/usr/sbin HOME=/root LANG=C.UTF-8 "$@"; }
[ -n "${LANGUAGES:-}" ] || in_new flatpak uninstall --system --noninteractive --force-remove \
	runtime/org.projectluma.Platform.Locale//44 >> "$IMG.apps.log" 2>&1 || echo "note: translations stay"
# flatpak cannot run these in a chroot
for t in "$R"/usr/share/flatpak/triggers/*.trigger; do
	in_new sh "/usr/share/flatpak/triggers/${t##*/}" /var/lib/flatpak || echo "note: ${t##*/}"
done
umount "$R/tmp" "$R/run" "$R/dev" "$R/sys" "$R/proc"

echo "adding the parts for the tablet"
I=$ROOT/out/data-linux/installer
K=${MOD##*/}
cp -r "$MOD" "$R/usr/lib/modules/$K"
depmod -b "$R" "$K"
cp -r "$I/firmware/ath10k" "$R/usr/lib/firmware/"
(cd "$I/files/common" && tar c .) | tar x -C "$R" --keep-directory-symlink --no-same-owner
(cd "$I/files/systemd" && tar c .) | tar x -C "$R" --keep-directory-symlink --no-same-owner
chmod 600 "$R"/etc/NetworkManager/system-connections/*
sed -n 's/^export //p' "$R/etc/profile.d/t585-video.sh" >> "$R/etc/environment"
sed -i 's/^SELINUX=.*/SELINUX=disabled/' "$R/etc/selinux/config"
rm -f "$R/etc/luma/device-kit.conf"
: > "$R/etc/fstab"
# This kernel has no snd-seq, and with Luma's file no sound driver would load
ln -sf /dev/null "$R/etc/modprobe.d/dist-alsa.conf"
printf '[zram0]\nzram-size = ram * 5 / 4\ncompression-algorithm = lz4\n' > "$R/etc/systemd/zram-generator.conf"
rm -f "$R"/etc/systemd/system/t585-swap.service "$R"/etc/systemd/system/t585-modem.service

# The first start is slow, and systemd stops a desktop that needs more than 90 seconds
mkdir -p "$R/etc/systemd/user.conf.d"
printf '[Manager]\nDefaultTimeoutStartSec=15min\n' > "$R/etc/systemd/user.conf.d/t585-slow-start.conf"

sysd() { systemctl --root="$R" "$@" >/dev/null 2>&1 || echo "note: systemctl $*"; }
sysd enable t585-audio.service t585-clock.service
# The account luma has the public password 1234, so nobody may come in over the network
sysd mask sshd.service sshd.socket
# No binder in this kernel, so no Android apps
sysd mask dev-binderfs.mount
# Nothing to update or to roll back here, and little memory
for u in rpm-ostreed.service rpm-ostreed-automatic.timer luma-updated.service luma-updated.timer \
	luma-update-check.service luma-update-boot.service luma-device-layer.service luma-device-boot.service \
	luma-device-boot-confirm.service greenboot-healthcheck.service greenboot-set-rollback-trigger.service \
	fwupd.service fwupd-refresh.timer packagekit.service bootloader-update.service; do
	ln -sf /dev/null "$R/etc/systemd/system/$u"
done
ln -sf /usr/lib/systemd/system/graphical.target "$R/etc/systemd/system/default.target"
: > "$R/etc/machine-id"
df -h "$R" | tail -1
umount "$R"
e2fsck -fp "$IMG" >/dev/null || [ $? = 1 ]
echo "done: $IMG   Sign in as luma, password 1234, and change it."
