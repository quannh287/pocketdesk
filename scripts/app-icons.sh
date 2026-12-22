#!/bin/sh
# Renders docs/brand/*.svg into the app icons of macOS, iOS and Android. Needs rsvg-convert (brew install librsvg).
# A new icon also needs: AppIconStyle (Swift), project.yml, AppIcon (Kotlin), and an alias, color and ic_launcher XML on Android.
set -eu
cd "$(dirname "$0")/.."
MAC=apps/macos/Sources/FocusDesk/Resources
IOS=apps/ios/Assets.xcassets
RES=apps/android/app/src/main/res
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

for id in clay flat pocket dial desk; do
  svg=docs/brand/$id.svg
  name=AppIcon-$id size=512
  # Clay is the bundle icon: iOS wants it under the plain name and the .icns needs 1024 px.
  [ $id = clay ] && name=AppIcon size=1024

  # macOS draws no mask of its own, so the tile sits on Apple's 824/1024 grid.
  sed 's/viewBox="0 0 1024 1024"/viewBox="-124.27 -124.27 1272.54 1272.54"/' "$svg" >"$TMP/mac.svg"
  rsvg-convert -w $size -h $size "$TMP/mac.svg" -o "$MAC/$name.png"

  # iOS masks the corners itself and rejects an alpha channel; the BMP round trip drops it.
  mkdir -p "$IOS/$name.appiconset"
  sed '/id="bg-tile"/s/ rx="230"//' "$svg" >"$TMP/ios.svg"
  rsvg-convert -w 1024 -h 1024 "$TMP/ios.svg" -o "$TMP/ios.png"
  sips -s format bmp "$TMP/ios.png" --out "$TMP/ios.bmp" >/dev/null
  sips -s format png "$TMP/ios.bmp" --out "$IOS/$name.appiconset/icon-1024.png" >/dev/null
  echo '{"images":[{"filename":"icon-1024.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}' >"$IOS/$name.appiconset/Contents.json"

  # Adaptive icon: 72 of the layer's 108 dp are visible, and the tile color is the background layer.
  sed -e '/id="bg-tile"/d' -e 's/viewBox="0 0 1024 1024"/viewBox="-256 -256 1536 1536"/' "$svg" >"$TMP/android.svg"
  rsvg-convert -w 432 -h 432 "$TMP/android.svg" -o "$RES/mipmap-xxxhdpi/ic_launcher_${id}_foreground.png"
done
