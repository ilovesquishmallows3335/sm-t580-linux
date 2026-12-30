# Luma (experiment)

[Luma](https://simplyluma.com) is a Fedora-based system with its own desktop. This is not a port that
Luma supports. **It has only run in an emulator so far**, with this kernel's settings, a
Cortex-A53 and 2 GB of memory.

`tools/luma/build-luma-image.sh` makes a file for the boot menu, like the other distros. The boot
image of the tablet stays as it is.

```
sudo tools/luma/build-luma-image.sh luma-nightly-...-aarch64-disk.sparse luma.img
```

The `.sparse` file is `disk_image` in
[Luma's list](https://media.simplyluma.com/media/aarch64/nightly/latest.json). Check its SHA-256.
Copy `luma.img` to `/data/linux/images/` on the tablet. It needs 8 to 10 GB there.

Sign in as `luma` with the password `1234`, and change it. SSH is turned off because of that password.

| Does not work | Why |
|---|---|
| Luma's updates and rollback | The system is copied out of ostree, into a normal file system |
| Android apps | The kernel has no binder |
| SELinux | Turned off, as in the Fedora of this project |

Luma's own apps are installed while the image is made. The tablet does not have enough memory for
that: in the emulator it used all of the 2 GB and all of the swap.

Compress the image with `zstd`, and send it with `tools/luma/send-luma.py` while the tablet is in TWRP.
It leaves out the empty parts, reads every piece back from the tablet, and goes on where it stopped.
Build its helper first:

```
aarch64-linux-gnu-gcc -O2 -static -s -o tools/luma/sparse-write tools/luma/sparse-write.c
```
