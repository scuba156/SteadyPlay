#!/bin/bash
set -euo pipefail

cd -- "$(dirname -- "$0")"
if [[ "$(/usr/bin/uname -s)" != Darwin ]]; then
    echo 'The native build needs macOS and the Xcode Command Line Tools.' >&2
    exit 1
fi

sdk="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
app="$PWD/build/SteadyPlay.app"
/bin/mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Clear the retired helper from any earlier build of this bundle.
/bin/rm -f "$app/Contents/Helpers/gamepolicyctl"
/usr/bin/xcrun --sdk macosx clang -isysroot "$sdk" -mmacosx-version-min=13.0 \
    -arch arm64 -arch x86_64 -fobjc-arc -fblocks -Wall -Wextra -O2 \
    Sources/*.m Sources/*.c \
    -framework AppKit -framework Foundation -framework Security -framework ServiceManagement \
    -o "$app/Contents/MacOS/SteadyPlay"
/bin/cp Info.plist "$app/Contents/Info.plist"
if [[ -n "${STEADYPLAY_RELEASE_TAG:-}" ]]; then
    if [[ ! "$STEADYPLAY_RELEASE_TAG" =~ ^[0-9A-Za-z.+-]+$ ]]; then
        echo 'STEADYPLAY_RELEASE_TAG contains invalid characters.' >&2
        exit 1
    fi
    release_core="${STEADYPLAY_RELEASE_TAG%%[-+]*}"
    bundle_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
    if [[ "${release_core#v}" != "$bundle_version" ]]; then
        echo 'STEADYPLAY_RELEASE_TAG must match the numeric version in Info.plist.' >&2
        exit 1
    fi
    /usr/libexec/PlistBuddy -c "Add :SteadyPlayReleaseTag string $STEADYPLAY_RELEASE_TAG" "$app/Contents/Info.plist"
fi
/bin/cp Resources/* "$app/Contents/Resources/"
if [[ -n "$(/usr/bin/find "$app" -name gamepolicyctl -print)" ]]; then
    echo 'The app bundle must use the locally provisioned Game Mode helper.' >&2
    exit 1
fi
/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --deep --strict "$app"
printf 'Built %s\n' "$app"
