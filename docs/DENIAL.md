# Denial Mobile (experiment)

[Denial Mobile](https://denialwm.org/mobile.html) is Arch Linux ARM with a touch desktop. Denial does not
support this tablet. **It has only run in an emulator so far**, with this kernel's settings, a
Cortex-A53, 2 GB of memory and another graphics driver.

`tools/denial/build-denial-image.sh` makes a file for the boot menu from Denial's own image. The boot
image of the tablet stays as it is.

```
sudo tools/denial/build-denial-image.sh userdata.img denial.img
```

`userdata.img` is in `denial-mobile-*.zip`, see
[Denial's guide](https://manual.denialwm.org/docs/install-on-a-phone/). Do not follow the rest of that
guide: it is for phones with another way to start.

Compress it with `zstd`, and send it while the tablet is in TWRP. It needs 4 GB there:

```
aarch64-linux-gnu-gcc -O2 -static -s -o tools/sparse-write tools/sparse-write.c
python3 tools/send-image.py denial.img.zst
```

**First start:** setup asks for language, time zone, Wi-Fi, your name, a password and a PIN. At **No
secure encryption** choose **Without encryption**. This kernel cannot encrypt files.

**Too slow?** In Denial's terminal, then restart. `sh speed.sh undo` takes it back:

```
curl -fLO https://raw.githubusercontent.com/ilovesquishmallows3335/sm-t580-linux/main/tools/denial/speed.sh
sh speed.sh
```

| What is different from Denial's image | Why |
|---|---|
| No Droidloom (Android apps) | The kernel has no binder. It is also half of the image |
| No `phonewave-boot`, `slot-success`, `ufs-boot-lpm` | They write boot partitions of phones |
| The tablet does not sleep, only the screen goes off | Nobody has tested if it wakes up again |
| pacman leaves `phonewave-image` alone | It would bring all of this back |

If Denial does not start: open the rescue shell, and on the PC run `python3 connect.py --distro denial`.
There, `journalctl -u denial` says why.
