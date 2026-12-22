#!/bin/bash
# Build local test packages without modifying the development app.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ ! -s publik-app-token.txt ]]; then
    echo "Register the app with Publik before packaging for distribution." >&2
    exit 1
fi
version=$(plutil -extract CFBundleShortVersionString raw Scripts/Info.plist)
build=$(plutil -extract CFBundleVersion raw Scripts/Info.plist)
name="Rimwave-Publik-$version-macOS-universal"
mkdir -p .build Releases
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
image="$stage/image"
artifacts="$stage/artifacts"
mount="$stage/mount"
mkdir -p "$image" "$artifacts" "$mount"

verify_bundle() {
    local app="$1" contents="$1/Contents"
    codesign --verify --all-architectures --strict --deep "$app"
    test "$(plutil -extract CFBundleShortVersionString raw "$contents/Info.plist")" = "$version"
    test "$(plutil -extract CFBundleVersion raw "$contents/Info.plist")" = "$build"
    test "$(plutil -extract CFBundleIdentifier raw "$contents/Info.plist")" = app.rimwave.publik
    cmp LICENSE "$contents/Resources/LICENSE.txt"
    cmp PRIVACY.md "$contents/Resources/PRIVACY.md"
    cmp TERMS.md "$contents/Resources/TERMS.md"
    cmp publik-app-token.txt "$contents/Resources/publik-app-token.txt"
    local binary
    for binary in "$contents/MacOS/RimwavePublik" "$contents/Frameworks/MediaRemoteAdapter.framework/MediaRemoteAdapter"; do
        lipo "$binary" -verify_arch arm64
        lipo "$binary" -verify_arch x86_64
        if LC_ALL=C grep -aFq '/Users/' "$binary"; then
            echo "Found a local user path in $binary" >&2
            return 1
        fi
    done
    cmp Vendor/mediaremote-adapter/LICENSE "$contents/Resources/MediaRemoteAdapter-LICENSE.txt"
    cmp Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl "$contents/Resources/mediaremote-adapter.pl"
    test "$(plutil -extract CFBundleIconFile raw "$contents/Info.plist")" = "Rimwave.icns"
    test -s "$contents/Resources/Rimwave.icns"
    test -s "$contents/Resources/RimwaveMenuTemplate.pdf"
}

Scripts/build.sh --universal "$image"
verify_bundle "$image/Rimwave Publik.app"
ditto -c -k --norsrc --keepParent "$image/Rimwave Publik.app" "$artifacts/$name.zip"
ditto -x -k "$artifacts/$name.zip" "$stage/extracted"
verify_bundle "$stage/extracted/Rimwave Publik.app"
ln -s /Applications "$image/Applications"
cp Scripts/Readme.txt "$image/Readme.txt"
cp Scripts/Readme.txt "$artifacts/Readme.txt"
hdiutil create -volname "Rimwave Publik $version" -srcfolder "$image" -fs HFS+ -format UDZO "$artifacts/$name.dmg"
hdiutil verify "$artifacts/$name.dmg"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$artifacts/$name.dmg"
trap 'hdiutil detach "$mount"' EXIT
verify_bundle "$mount/Rimwave Publik.app"
test "$(readlink "$mount/Applications")" = /Applications
hdiutil detach "$mount"
trap - EXIT
(
    cd "$artifacts"
    shasum -a 256 "$name.dmg" "$name.zip" > SHA256SUMS.txt
    shasum -a 256 -c SHA256SUMS.txt
)
out="Releases/$version"
if [[ -e "$out" ]]; then
    out=$(mktemp -d "Releases/$version.XXXXXX")
    out="$out/packages"
fi
mv "$artifacts" "$out"
printf 'Verified local packages in %s/%s\n' "$PWD" "$out"
