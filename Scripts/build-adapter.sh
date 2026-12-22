#!/bin/bash
set -euo pipefail
contents="${1:?Pass the app Contents directory}"
vendor="$(dirname "$0")/../Vendor/mediaremote-adapter"
name=MediaRemoteAdapter
framework="$contents/Frameworks/$name.framework"
version="$framework/Versions/A"
mkdir -p "$version/Resources" "$contents/Resources"

# Mirror the upstream framework target with the macOS Command Line Tools.
# The system Perl process loads the framework separately from the Swift host.
xcrun --sdk macosx clang -dynamiclib -O2 -fobjc-arc -fvisibility=default \
    -mmacosx-version-min=14.0 -arch arm64 -arch x86_64 \
    -install_name "@rpath/$name.framework/Versions/A/$name" \
    -I"$vendor/include" -I"$vendor/src" \
    "$vendor"/src/{adapter,private,utility}/*.m \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    -o "$version/$name"

cat > "$version/Resources/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.vandenbe.$name</string>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundleExecutable</key><string>$name</string>
    <key>CFBundlePackageType</key><string>FMWK</string>
    <key>CFBundleShortVersionString</key><string>0.9.1</string>
    <key>CFBundleVersion</key><string>0.9.1</string>
</dict>
</plist>
PLIST

ln -sfn A "$framework/Versions/Current"
ln -sfn "Versions/Current/$name" "$framework/$name"
ln -sfn Versions/Current/Resources "$framework/Resources"
codesign --force --sign - "$framework"
codesign --verify --strict "$framework"
install -m 644 "$vendor/bin/mediaremote-adapter.pl" "$contents/Resources/"
install -m 644 "$vendor/LICENSE" "$contents/Resources/MediaRemoteAdapter-LICENSE.txt"
