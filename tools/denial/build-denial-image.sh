#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Makes an image of Denial Mobile (https://denialwm.org) for the boot menu. Experimental.
#
#   sudo tools/denial/build-denial-image.sh userdata.img denial.img [GB]
#
# userdata.img is from Denial's own denial-mobile-*.zip: Arch Linux ARM without a kernel.
# Needs: simg2img (android-sdk-libsparse-utils), rsync, e2fsprogs, kmod, and a build of this
# project in out/. On a PC that is not arm64 also qemu-user-static with binfmt.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
IN=$1 IMG=$2 GB=${3:-8}
MOD=$(echo "$ROOT"/out/data-linux/modules/*)
I=$ROOT/out/data-linux/installer
[ -s "$MOD/t585-build" ] || { echo "run scripts/build.sh and build-release.sh first" >&2; exit 1; }
W=$(mktemp -d "$(dirname "$(readlink -f "$IMG")")/.denial.XXXX")
R=$W/new
clean() {
	for d in tmp run dev sys proc; do umount "$R/$d" 2>/dev/null || true; done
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
mount -o loop,ro "$IN" "$W/old"
grep -q '^ID=archarm' "$W/old/etc/os-release" && [ -x "$W/old/usr/bin/denial-session" ] ||
	{ echo "$1 is not Denial Mobile" >&2; exit 1; }

rm -f "$IMG"; truncate -s "${GB}G" "$IMG"
# As in Denial's image. Without these, its setup changes the file system while it is in use
mkfs.ext4 -q -F -m 1 -O encrypt,stable_inodes -L denial "$IMG"
mount -o loop "$IMG" "$R"
echo "copying the system"
# Droidloom runs Android apps. It is half of the image, and needs binder in the kernel
rsync -aHAX --numeric-ids --exclude '/usr/lib/droidloom/**' --exclude /lost+found "$W/old/" "$R/"

echo "removing what this tablet cannot use"
for d in proc sys dev; do mount --bind /$d "$R/$d"; done
mount -t tmpfs tmpfs "$R/run"; mount -t tmpfs tmpfs "$R/tmp"
in_new() { chroot "$R" /usr/bin/env -i PATH=/usr/bin HOME=/root LANG=C.UTF-8 "$@"; }
# Three of them write boot partitions of phones. This tablet has another boot image
# Droidloom's own hooks call programs that were not copied
grep -lF /usr/lib/droidloom "$R"/usr/share/libalpm/hooks/*.hook | xargs -r rm
gone=$(in_new pacman -Qq | grep -xE 'droidloom-.*|phonewave-boot|slot-success|ufs-boot-lpm')
in_new pacman -Rdd --noconfirm $gone > "$IMG.log" 2>&1 || { tail -n 20 "$IMG.log" >&2; exit 1; }
rm -rf "$R/usr/lib/droidloom"
# Droidloom's packages are not signed, and phonewave-image would bring all of these back
sed -i '\,/etc/pacman.d/droidloom.conf,d' "$R/etc/pacman.conf"
sed -i "/^\[options\]/a IgnorePkg = phonewave-image $(echo $gone)" "$R/etc/pacman.conf"
echo 'NoExtract = usr/bin/phonewave-boot usr/bin/slot-success usr/bin/ufs-boot-lpm' \
	>> "$R/etc/pacman.d/phonewave-noextract.conf"
umount "$R/tmp" "$R/run" "$R/dev" "$R/sys" "$R/proc"

echo "adding the parts for the tablet"
K=${MOD##*/}
mkdir -p "$R/usr/lib/modules" "$R/usr/lib/firmware"
cp -r "$MOD" "$R/usr/lib/modules/$K"
depmod -b "$R" "$K"
cp -r "$I/firmware/ath10k" "$R/usr/lib/firmware/"
C=$I/files/common
for f in usr/local/bin/gtaxllte-audio-init.sh usr/local/sbin/t585-clock \
	etc/wireplumber/wireplumber.conf.d/51-camera-sides.conf \
	etc/NetworkManager/conf.d/90-usb-gadget.conf \
	etc/NetworkManager/system-connections/usb-to-pc.nmconnection; do
	install -D -m "$(stat -c %a "$C/$f")" "$C/$f" "$R/$f"
done
for u in t585-audio t585-clock; do
	install -D -m 644 "$I/files/systemd/etc/systemd/system/$u.service" "$R/etc/systemd/system/$u.service"
	systemctl --root="$R" enable "$u.service" >/dev/null 2>&1
done
# The boot menu mounts the file. There is no partition with Denial's UUID
echo "# Mounted by the boot menu" > "$R/etc/fstab"
# 2 GB of memory: more compressed swap, and faster
mkdir -p "$R/etc/systemd/system/zram-swap.service.d"
printf '[Service]\nExecStart=\nExecStart=/usr/bin/zram-swap start --percent 125 --algorithm lz4\n' \
	> "$R/etc/systemd/system/zram-swap.service.d/t585.conf"
# Denial sleeps after 5 minutes. Nobody has tested if this tablet wakes up again, so only
# the screen goes off. To try it: delete this file and restart
mkdir -p "$R/etc/systemd/sleep.conf.d"
printf '[Sleep]\nAllowSuspend=no\nAllowHibernation=no\nAllowSuspendThenHibernate=no\nAllowHybridSleep=no\n' \
	> "$R/etc/systemd/sleep.conf.d/t585.conf"
df -h "$R" | tail -1
umount "$R"
e2fsck -fp "$IMG" >/dev/null || [ $? = 1 ]
echo "done: $IMG"
