#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""Put a system for the boot menu on the tablet.

  python3 send-image.py denial.img.zst

The image can also be in parts: denial.img.zst.part1, .part2 and so on. SHA256SUMS, if it is
there, is used to check them first. The tablet must be in TWRP, with the USB cable connected.
sparse-write must be in the same folder. Was it stopped? Start it again, it goes on.
Needs adb and zstd (Debian, Ubuntu: apt install adb zstd. Arch: pacman -S android-tools zstd).
"""
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL, PIECE = "/tmp/sparse-write", "/tmp/image-piece"
NEED = {"luma": 8500, "denial": 4000, "cheip": 3000}  # MB: the system, and a little room for files
STEP = 64 << 20


def die(text):
    sys.exit("\n" + text)


def adb(*args):
    r = subprocess.run(["adb", *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return r.returncode, r.stdout.decode(errors="replace").strip()


def sh(text):
    return adb("shell", text)[1]


def find_parts(image):
    if os.path.exists(image):
        return [image]
    parts = []
    while os.path.exists(f"{image}.part{len(parts) + 1}"):
        parts.append(f"{image}.part{len(parts) + 1}")
    if not parts:
        die(f"{image} is missing.")
    return parts


def check(parts, sums):
    """Every part that SHA256SUMS names must be here and undamaged."""
    if not os.path.exists(sums):
        return
    want = {}
    for line in open(sums):
        digest, name = line.split()
        want[name.lstrip("*")] = digest
    have = {os.path.basename(p): p for p in parts}
    missing = [n for n in want if n not in have]
    if missing and not (len(parts) == 1 and parts[0].endswith(".zst")):
        die("Missing: " + ", ".join(missing))
    print("Checking the files ...")
    for name, path in have.items():
        with open(path, "rb") as f:
            if name in want and hashlib.file_digest(f, "sha256").hexdigest() != want[name]:
                die(f"{name} is damaged. Download it again.")


def feed(parts, pipe):
    try:
        for p in parts:
            with open(p, "rb") as f:
                shutil.copyfileobj(f, pipe, 1 << 20)
        pipe.close()
    except OSError:
        pass


def send(data, at, digest, folder, to):
    """One piece: push it, let the tablet write it and read it back. Up to 4 times."""
    path = os.path.join(folder, "piece")
    with open(path, "wb") as f:
        f.write(data)
    said = []
    for _ in range(4):
        code, out = adb("push", path, PIECE)
        if code:
            said.append("push: " + out[-200:])
            continue
        out = sh(f"{TOOL} put {PIECE} {to} {at}")
        if out.split() == ["SUM", digest]:
            return len(said)
        said.append("tablet: " + (out[-200:] or "no answer"))
    die(f"The piece at {at >> 20} MB does not arrive. What happened:\n  " + "\n  ".join(said)
        + "\nWhat arrived is kept. Try another cable or USB port, and start again.\n"
        + "Last lines of the tablet's kernel:\n" + sh("dmesg | tail -n 5"))


def main():
    if len(sys.argv) != 2 or not sys.argv[1].endswith(".img.zst"):
        sys.exit(__doc__.strip())
    image = sys.argv[1]
    name = os.path.basename(image)[:-len(".img.zst")]
    if not re.fullmatch(r"[A-Za-z0-9._-]+", name):
        die("Use only letters, digits, dots and - in the name of the image.")
    to = f"/data/linux/images/{name}.img"
    part = to + ".part"
    need = NEED.get(name, 4000) * 1024
    helper = os.path.join(HERE, "sparse-write")
    for tool in ("adb", "zstd"):
        if not shutil.which(tool):
            die(f"{tool} is missing. Debian, Ubuntu: apt install adb zstd. "
                "Arch: pacman -S android-tools zstd")
    parts = find_parts(image)
    if not os.path.exists(helper):
        die(f"{helper} is missing.")
    check(parts, os.path.join(os.path.dirname(os.path.abspath(image)), "SHA256SUMS"))
    if sh("id -u") != "0":
        die("No access to the tablet. Start TWRP, connect the cable, and try again.")
    if sh("grep -c ' /data ' /proc/mounts") == "0":
        die("/data is not open in TWRP.")
    if sh("[ -d /data/linux/images ] && echo yes") != "yes":
        die("/data/linux/images is missing. Flash the zip of the boot menu first.")
    if sh(f"[ -e {to} ] && echo yes") == "yes":
        die(f"{to} is there already. Delete it in TWRP first, if you do not need it.")
    going_on = sh(f"[ -e {part} ] && echo yes") == "yes"
    free = int(sh("df -k /data | tail -n 1").split()[-3])
    if going_on:
        free += int(sh(f"du -k {part}").split()[0])
    if free < need:
        die(f"Only {free / 1048576:.1f} GB free on the tablet. {name} needs {need / 1048576:.1f} GB.")
    code, out = adb("push", helper, TOOL)
    if code:
        die("The helper could not be copied: " + out)
    sh(f"chmod 755 {TOOL}")
    if (out := sh(TOOL)) != "ERROR usage":
        die("The helper does not run on the tablet. It says: " + (out or "nothing"))

    print("Going on where it stopped." if going_on else "Copying. This takes 5 to 20 minutes.",
          "Do not unplug the cable.")
    unpack = subprocess.Popen(["zstd", "-dc"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    threading.Thread(target=feed, args=(parts, unpack.stdin), daemon=True).start()
    at = again = 0
    with tempfile.TemporaryDirectory() as folder:
        while data := unpack.stdout.read(STEP):
            if data.count(0) != len(data):
                digest = hashlib.sha256(data).hexdigest()
                if not going_on or sh(f"{TOOL} sum {part} {at} {len(data)}").split() != ["SUM", digest]:
                    again += send(data, at, digest, folder, part)
            at += len(data)
            print(f"\r{at / (1 << 30):.1f} GB, each piece checked", end="", flush=True)
    sh(f"rm -f {PIECE}")
    if unpack.wait():
        die(f"{image} is damaged. Download it again.")
    if (out := sh(f"{TOOL} size {part} {at}")) != "OK":
        die("The file could not be finished: " + out)
    sh(f"mv {part} {to}; sync")
    if sh(f"[ -s {to} ] && echo yes") != "yes":
        die("The file could not be finished.")
    if again:
        print(f"\nNote: {again} pieces had to be sent again. The cable or the port may be bad.", end="")
    print(f"\nDone. Restart the tablet and choose {name} in the boot menu.")
    if name == "luma":
        print("Sign in as Luma, password 1234, and change it.")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        die("Stopped. Start it again and it goes on from here.")
