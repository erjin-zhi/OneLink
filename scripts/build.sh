#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
BIN="$(swift build -c release --show-bin-path)/OneLink"
# Sign outside iCloud Drive. FinderInfo added by file providers can invalidate signing.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/onelink.XXXXXXXX")"
APP="$STAGE/唤邻.app"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
install -m 755 "$BIN" "$APP/Contents/MacOS/OneLink"
strip -x "$APP/Contents/MacOS/OneLink"
install -m 644 Resources/Info.plist "$APP/Contents/Info.plist"
# Both appearances share the base name in the source plist and the same
# packing rules. Version the files so macOS won't reuse an older icon.
PLIST="$APP/Contents/Info.plist"
BASE="$(plutil -extract CFBundleIconFile raw "$PLIST")"
pack_icon() {
    local name="$1" key="$2" source="Resources/$1.png" digest icon
    digest="$(shasum -a 256 "$source" | cut -c 1-12)"
    icon="$name-$digest.icns"
    swift scripts/PackIcon.swift "$source" "$STAGE/$name.iconset"
    iconutil -c icns "$STAGE/$name.iconset" -o "$APP/Contents/Resources/$icon"
    plutil -replace "$key" -string "$icon" "$PLIST"
}
pack_icon "$BASE" CFBundleIconFile
pack_icon "$BASE-Dark" OneLinkDarkIconFile
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$APP"
codesign --verify --strict "$APP"
mkdir -p build
# Never merge a previous build's icon resources into the newly signed bundle.
DEST="build/唤邻.app"
if [[ -e "$DEST" ]]; then
    [[ ! -L "$DEST" && "$(plutil -extract CFBundleIdentifier raw "$DEST/Contents/Info.plist")" == "$(plutil -extract CFBundleIdentifier raw "$PLIST")" ]]
    mv "$DEST" "$STAGE/previous.app"
fi
ditto --norsrc "$APP" "$DEST"
ditto -c -k --norsrc --keepParent "$APP" "build/OneLink.zip"
# File providers may add FinderInfo to the working copy. Verify the actual
# installable archive after a round trip in the same clean staging directory.
ditto -x -k "build/OneLink.zip" "$STAGE/check"
codesign --verify --deep --strict "$STAGE/check/唤邻.app"
codesign --verify "build/唤邻.app"
echo "$PWD/build/唤邻.app"
