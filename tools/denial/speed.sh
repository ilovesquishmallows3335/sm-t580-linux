#!/bin/sh
# SPDX-License-Identifier: GPL-2.0
# Makes Denial lighter for the small GPU of this tablet. Run it in Denial's terminal:
#   sh speed.sh        no blur, solid panels, full GPU clock
#   sh speed.sh undo   as before
set -eu
[ "$(id -u)" != 0 ] || { echo "Run it as your own user, without sudo."; exit 1; }
S=${XDG_CONFIG_HOME:-$HOME/.config}/denial/settings.json
U=/etc/systemd/system/t585-gpu.service
if [ "${1:-}" = undo ]; then
	[ ! -e "$S.before-speed" ] || mv "$S.before-speed" "$S"
	sudo systemctl disable --now t585-gpu.service 2>/dev/null || true
	sudo rm -f "$U"; sudo systemctl daemon-reload
	echo "Undone. Restart the tablet."; exit 0
fi
[ -s "$S" ] || { echo "$S is missing. Is this Denial?"; exit 1; }
[ -e "$S.before-speed" ] || cp -p "$S" "$S.before-speed"
python3 - "$S" <<'P'
import json, os, sys
path = sys.argv[1]
doc = json.load(open(path))
look = doc.setdefault("appearance", {})
look["transparencyMode"] = "off"
look.setdefault("glass", {}).update(blurSigma=0, quality=0.25)
with open(path + ".new", "w") as f:
    json.dump(doc, f, indent=2)
os.chmod(path + ".new", os.stat(path).st_mode & 0o777)
os.replace(path + ".new", path)
P
sudo tee "$U" >/dev/null <<'P'
[Unit]
Description=Full clock for the graphics chip
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'for g in /sys/class/devfreq/*gpu*/governor; do echo performance > "$g"; done'
ExecStop=/bin/sh -c 'for g in /sys/class/devfreq/*gpu*/governor; do echo simple_ondemand > "$g"; done'
[Install]
WantedBy=multi-user.target
P
sudo systemctl daemon-reload
sudo systemctl enable --now t585-gpu.service || echo "The GPU clock could not be set. The rest is done."
echo "Done. Restart the tablet."
