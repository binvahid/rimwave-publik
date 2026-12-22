#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

app="Rimwave Publik.app"
options=(-c release)
if [[ $# == 2 && "$1" == --universal && -n "$2" ]]; then
    # Assemble a clean bundle away from any running development copy.
    app="$2/Rimwave Publik.app"
    if [[ -e "$app" ]]; then
        echo "Staging directory already contains Rimwave Publik.app" >&2
        exit 1
    fi
    options+=(--scratch-path .build/universal --arch arm64 --arch x86_64)
elif [[ $# != 0 ]]; then
    echo "Usage: $0 [--universal staging-directory]" >&2
    exit 2
fi

if [[ -f publik-app-token.txt ]]; then
    LC_ALL=C awk 'NR != 1 || $0 !~ /^pat_[[:alnum:]_-]+$/ { exit 1 } END { if (NR != 1) exit 1 }' publik-app-token.txt ||
        { echo 'Invalid Publik application token' >&2; exit 1; }
fi
swift build "${options[@]}"
bin="$(swift build "${options[@]}" --show-bin-path)"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
install -m 755 "$bin/Rimwave" "$contents/MacOS/RimwavePublik"
if [[ $# == 2 ]]; then
    # SwiftPM embeds absolute object and source paths in the debug map.
    xcrun strip -S -x "$contents/MacOS/RimwavePublik"
fi
install -m 644 Scripts/Info.plist "$contents/Info.plist"
Scripts/build-adapter.sh "$contents"
resource="$contents/Resources/publik-app-token.txt"
if [[ -f publik-app-token.txt ]]; then
    install -m 644 publik-app-token.txt "$resource"
else
    rm -f "$resource"
    echo "Unconfigured build. Publik registration is required before sign-in." >&2
fi
install -m 644 LICENSE "$contents/Resources/LICENSE.txt"
install -m 644 PRIVACY.md TERMS.md "$contents/Resources/"

swift Scripts/Icon.swift .build/Rimwave.iconset
iconutil --convert icns .build/Rimwave.iconset --output "$contents/Resources/Rimwave.icns"
install -m 644 .build/RimwaveMenuTemplate.pdf "$contents/Resources/RimwaveMenuTemplate.pdf"
codesign --force --sign - "$app"
codesign --verify --strict --deep --all-architectures "$app"
printf 'Built %s\n' "$app"
