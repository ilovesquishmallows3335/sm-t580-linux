# Cheip OS (experiment)

[Cheip OS](https://github.com/cheipstudio-cmyk/cheip-os) is a small touch system for old phones and
tablets, on postmarketOS. It has a port for the SM-T585, with its own boot image. This is another way:
a file for the boot menu, with the kernel of this project. **It has only run in an emulator so far**,
with this kernel's settings, a Cortex-A53 and 2 GB of memory. There it needed about 100 MB of memory.

```
git clone --depth 1 https://github.com/cheipstudio-cmyk/cheip-os
sudo CHEIP_SHELL=cheip-shell-aarch64 tools/cheip/build-cheip-image.sh oneplus-fajita.img cheip-os cheip.img
```

`oneplus-fajita.img.xz` is in the project's
[release "ports"](https://github.com/cheipstudio-cmyk/cheip-os/releases/tag/ports). Unpack it with `xz`.
`cheip-shell-aarch64` is in the [release "shell-dev"](https://github.com/cheipstudio-cmyk/cheip-os/releases/tag/shell-dev):
the same shell with the Skia renderer, which the SM-T585 port found the fastest on this GPU.
The script takes out everything that belongs to that phone. Compress the result with `zstd`, and send
it with `tools/send-image.py` while the tablet is in TWRP. It needs 3 GB there.

The user is `cheip` with the password `147147`. **Everybody can know it**, so change it: `passwd`.

| What is different | Why |
|---|---|
| No kernel package, and nothing that makes a boot image | The original writes the boot partition at updates |
| The developers' SSH key for repairs over USB is off, and SSH too | It gives them root on the device |
| Homes and swap stay in the image | The SM-T585 port puts them on USERDATA, where the boot menu has its files |
| No overclock | The port runs the processor at 1690 MHz. This kernel stays at 1586 MHz |
| No Android apps | The kernel has no binder |
