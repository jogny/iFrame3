#!/usr/bin/env bash
set -euo pipefail
sdk=$1
lib=$2
out=$3
bindir=${4:-}
mkdir -p "$out/obj" "$out/stubs"
awk '{print} /^exports:$/ {
  print "  - archs: [ armv7 ]"
  print "    symbols: [ _memcmp, _memcpy, _memmove, _memset, _strchr, _strcmp, _strncmp ]"
}' "$sdk/usr/lib/libSystem.B.tbd" > "$out/stubs/libSystem.tbd"

CFLAGS=(-target armv7-apple-ios9.0 -isysroot "$sdk" -Os -DHAVE_CONFIG_H "-D_U_=__attribute__((unused))" -I"$lib/include" -I"$lib/include/apple" -I"$lib/include/smb2")
for src in "$lib"/lib/*.c; do
  clang "${CFLAGS[@]}" -c "$src" -o "$out/obj/$(basename "$src" .c).o"
done
for m in FrameApp PhotoLibrary PhotoStore; do
  clang -target armv7-apple-ios9.0 -isysroot "$sdk" -Os -fobjc-arc -fblocks -I"$lib/include" -c "ios/$m.m" -o "$out/obj/$m.o"
done
export LD_LIBRARY_PATH="$(dirname "$bindir")/lib:$bindir:${LD_LIBRARY_PATH:-}"
mkdir -p "$out/ldbin"
LD64=$(ls "$bindir"/*-ld64 "$bindir"/*-ld 2>/dev/null | head -1)
echo "using linker: $LD64"
ln -sf "$LD64" "$out/ldbin/ld"
clang -target armv7-apple-ios9.0 -isysroot "$sdk" -miphoneos-version-min=9.0 -B"$out/ldbin" -L"$out/stubs" \
  -o "$out/IFrame3Native" "$out"/obj/*.o \
  -framework UIKit -framework ImageIO -framework QuartzCore -framework Foundation -framework CoreGraphics -lobjc -lSystem
chmod 755 "$out/IFrame3Native"

app="$out/Payload/IFrame3Native.app"
mkdir -p "$app"
cp ios/Info.plist "$app/"
CONVERT=$(command -v magick || command -v convert)
for scale in 1 2; do
  suffix=""
  if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
  "$CONVERT" ios/home-icon.png -resize "$((76 * scale))x$((76 * scale))" "PNG24:$app/FrameIcon$suffix.png"
  mark="$app/FrameMark$suffix.png"
  "$CONVERT" ios/frame-mark.png -resize "$((192 * scale))x$((192 * scale))" "PNG24:$mark"
  "$CONVERT" "$mark" -background black -gravity center -extent "$((768 * scale))x$((1024 * scale))" "PNG24:$app/FrameLaunch-Portrait$suffix.png"
  "$CONVERT" "$mark" -background black -gravity center -extent "$((1024 * scale))x$((768 * scale))" "PNG24:$app/FrameLaunch-Landscape$suffix.png"
done
cp "$out/IFrame3Native" "$app/IFrame3Native"
mkdir -p "$out/debian/Applications" "$out/debian/DEBIAN"
cp -R "$app" "$out/debian/Applications/"
sed "s/^Version: .*/Version: 0.2-1/" ios/control > "$out/debian/DEBIAN/control"
dpkg-deb --root-owner-group -Zgzip --build "$out/debian" "$out/frame-linux.deb"
ls -la "$out/frame-linux.deb"