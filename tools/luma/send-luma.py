#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""Put luma.img.zst on the tablet, as a system for the boot menu.

  python3 send-luma.py [luma.img.zst]

The image can also be in parts: luma.img.zst.part1, .part2 and so on. SHA256SUMS, if it is
there, is used to check them first. The tablet must be in TWRP, with the USB cable connected. sparse-write must be in the
same folder. Needs adb and zstd (Debian, Ubuntu: sudo apt install adb zstd).
"""
import hashlib
import os
import shutil
import subprocess
import sys
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
TO, TOOL = "/data/linux/images/luma.img", "/tmp/sparse-write"
NEED = 8500 * 1024  # KB: the system, and a little room for files


def die(text):
    sys.exit("\n" + text)


def sh(text):
    r = subprocess.run(["adb", "shell", text], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return r.stdout.decode(errors="replace").strip()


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
    if missing:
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


def main():
    image = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "luma.img.zst")
    helper = os.path.join(HERE, "sparse-write")
    for tool in ("adb", "zstd"):
        if not shutil.which(tool):
            die(f"{tool} is missing. Debian, Ubuntu: sudo apt install adb zstd")
    parts = [image]
    if not os.path.exists(image):
        parts = []
        while os.path.exists(f"{image}.part{len(parts) + 1}"):
            parts.append(f"{image}.part{len(parts) + 1}")
    if not parts:
        die(f"{image} is missing.")
    if not os.path.exists(helper):
        die(f"{helper} is missing.")
    check(parts, os.path.join(os.path.dirname(os.path.abspath(image)), "SHA256SUMS"))
    if sh("id -u") != "0":
        die("No access to the tablet. Start TWRP, connect the cable, and try again.")
    if sh("grep -c ' /data ' /proc/mounts") == "0":
        die("/data is not open in TWRP.")
    if sh("[ -d /data/linux/images ] && echo yes") != "yes":
        die("/data/linux/images is missing. Flash the zip of the boot menu first.")
    if sh(f"[ -e {TO} ] && echo yes") == "yes":
        die(f"{TO} is there already. Delete it in TWRP first, if you do not need it.")
    free = int(sh("df -k /data | tail -n 1").split()[-3])
    if free < NEED:
        die(f"Only {free / 1048576:.1f} GB free on the tablet. Luma needs {NEED / 1048576:.1f} GB.")
    subprocess.run(["adb", "push", helper, TOOL], check=True, stdout=subprocess.DEVNULL)
    sh(f"chmod 755 {TOOL}")

    print("Copying. Do not unplug the cable. This takes 5 to 20 minutes.")
    unpack = subprocess.Popen(["zstd", "-dc"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    send = subprocess.Popen(["adb", "exec-in", f"{TOOL} {TO}.part"], stdin=subprocess.PIPE,
                            stdout=subprocess.DEVNULL)
    threading.Thread(target=feed, args=(parts, unpack.stdin), daemon=True).start()
    digest, done = hashlib.sha256(), 0
    try:
        while part := unpack.stdout.read(1 << 20):
            digest.update(part)
            send.stdin.write(part)
            done += len(part)
            if done % (100 << 20) == 0:
                print(f"\r{done / (1 << 30):.1f} GB", end="", flush=True)
        send.stdin.close()
    except OSError:
        unpack.kill()
        send.wait()
        sh(f"rm -f {TO}.part")
        die("The connection was lost. Connect the cable again and start again.")
    send.wait()
    if unpack.wait():
        sh(f"rm -f {TO}.part")
        die(f"{image} is damaged. Download it again.")
    print("\nChecking the copy. This takes some minutes.")
    # The tool may still be writing when adb is done
    sh("n=0; while pidof sparse-write >/dev/null && [ $n -lt 300 ]; do sleep 1; n=$((n + 1)); done; sync")
    if sh(f"sha256sum {TO}.part").split()[:1] != [digest.hexdigest()]:
        sh(f"rm -f {TO}.part")
        die("The copy is not the same, so it was deleted. Try another cable or USB port.")
    sh(f"mv {TO}.part {TO}; sync")
    print("Done. Restart the tablet and choose luma in the boot menu.\n"
          "Sign in as Luma, password 1234, and change it.")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        die("Stopped.")
