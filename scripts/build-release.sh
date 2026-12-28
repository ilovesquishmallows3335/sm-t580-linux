#!/bin/sh
# Copyright (C) 2026 0xweird0
# https://github.com/0xweird0/sm-t585-linux
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
OUT=${OUT:-$ROOT/out}
export TZ=UTC
DAY=${BUILD_DAY:-$(date +%Y-%m-%d)}
export OUT BUILD_DAY="$DAY"
MODELS=${MODELS:-"t585 t580"}
boot() {
	case $1 in
	t585) echo "$OUT/boot-gtaxllte-linux-root.img" ;;
	t580) echo "$OUT/boot-gtaxlwifi-linux-root.img" ;;
	*) echo "unknown tablet: $1 (t585 or t580)" >&2; return 1 ;;
	esac
}
for m in $MODELS; do
	img=$(boot "$m") || exit 1
	[ -s "$img" ] || { echo "$img is missing, run scripts/build.sh first" >&2; exit 1; }
done
"$ROOT/scripts/build-data-folder.sh"
D=$OUT/release/files
rm -rf "$OUT/release"
for m in $MODELS; do
M=$D/META-INF/com/google/android
mkdir -p "$M"
cp "$(boot "$m")" "$D/boot.img"
echo "$m" > "$D/tablet"
any=
[ -z "${ANY_TABLET:-}" ] || { any=any-tablet; echo "warns only" > "$D/$any"; }
cp "$OUT/data-linux.tar.gz" "$ROOT/scripts/install-on-tablet.sh" "$D/"
cp "$ROOT/scripts/twrp-update-binary" "$M/update-binary"
echo "# TWRP runs update-binary" > "$M/updater-script"
cd "$D"
sha256sum boot.img data-linux.tar.gz tablet > SHA256SUMS
find . -exec touch -d "$DAY" {} +
python3 -m zipfile -c "../$m-linux.zip" META-INF boot.img data-linux.tar.gz tablet $any install-on-tablet.sh SHA256SUMS
cd ..
rm -r files
done
mkdir -p maker/animation-maker
for f in README.md anim.js build-fx.sh fx.c fx.wasm index.html maker.py make-themes.py preview.html worker.js; do
	cp "$ROOT/animation-maker/$f" maker/animation-maker/
done
cp "$ROOT/LICENSE" maker/animation-maker/
find maker -exec touch -d "$DAY" {} +
(cd maker && python3 -m zipfile -c ../animation-maker.zip animation-maker)
rm -r maker
cp "$ROOT/scripts/boot-backup.py" "$ROOT/scripts/connect.py" .
for m in $MODELS; do python3 -m zipfile -l "$m-linux.zip"; done
sha256sum ./*-linux.zip animation-maker.zip boot-backup.py connect.py
