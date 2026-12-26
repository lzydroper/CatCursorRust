#!/bin/zsh
# Builds the native macOS app: shared Rust core/render (static library) + Swift AppKit/SwiftUI shell.
set -eu
cd "${0:A:h}"
export PATH="$HOME/.cargo/bin:$PATH"
cargo build --release --lib

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/猫猫光标.app"
icons="$stage/AppIcon.iconset"
mkdir -p "$app/Contents/"{MacOS,Resources} "$icons" dist
for size in 16 32 128 256 512; do
    sips -z $size $size Assets/AppIcon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -z $((size*2)) $((size*2)) Assets/AppIcon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
cp macos/Info.plist "$app/Contents/Info.plist"
arch=$(uname -m)
swiftc -O -swift-version 5 -target "$arch-apple-macosx14.0" \
    -import-objc-header macos/catcursor.h \
    macos/main.swift macos/Engine.swift macos/SpriteView.swift \
    macos/OverlayController.swift macos/SettingsView.swift \
    target/release/libcat_cursor.a \
    -framework AppKit -framework SwiftUI -framework QuartzCore \
    -framework CoreGraphics -framework Foundation -framework ServiceManagement \
    -o "$app/Contents/MacOS/CatCursor"
strip -x "$app/Contents/MacOS/CatCursor" || true
xattr -cr "$app"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/CatCursor-macOS-$arch.zip"
mv "$stage/CatCursor-macOS-$arch.zip" "dist/CatCursor-macOS-$arch.zip"
ditto --norsrc --noextattr "$app" "dist/猫猫光标.app"
codesign --verify "dist/猫猫光标.app"
echo "built dist/CatCursor-macOS-$arch.zip"
