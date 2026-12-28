#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Pin the public certificate, never a display name that can select a different team.
# A certificate renewal requires an explicit review of the new signing identity.
readonly personal_cert=B8EF81FCF5BC3BA4C71E4A60306CE02AB2CCF373
readonly personal_team=ZT8P73UG6S
[[ $# == 0 || ( $# == 1 && $1 == --release ) ]] || { echo "Usage: $0 [--release]" >&2; exit 2; }
identity="${SIGN_IDENTITY:--}"
if [[ ${1:-} == --release || "$(git config --local --bool --get onelink.personalSigning 2>/dev/null || true)" == true ]]; then
    if [[ -n ${SIGN_IDENTITY:-} && $identity != "$personal_cert" ]]; then
        echo "签名与指定的个人证书不符，已停止构建。" >&2
        exit 1
    fi
    identity=$personal_cert
    if ! security find-identity -v -p codesigning | awk -v cert="$identity" \
        '$2 == cert && /"Apple Development:/ { found = 1 } END { exit !found }'; then
        echo "找不到指定的个人 Apple Development 证书，已停止构建。" >&2
        exit 1
    fi
fi
swift build --disable-automatic-resolution -c release -Xcc "-fmacro-prefix-map=$PWD=." -Xcxx "-fmacro-prefix-map=$PWD=."
BIN="$(swift build --disable-automatic-resolution -c release --show-bin-path)"
# Sign outside iCloud Drive. FinderInfo added by file providers can invalidate signing.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/onelink.XXXXXXXX")"
APP="$STAGE/唤邻.app"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
install -m 755 "$BIN/OneLink" "$APP/Contents/MacOS/OneLink"
strip -S -x "$APP/Contents/MacOS/OneLink"
# Preserve the framework's internal symlinks, installer and XPC services.
ditto --norsrc --noextattr "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install -m 644 .build/artifacts/sparkle/Sparkle/LICENSE "$APP/Contents/Resources/Sparkle-LICENSE.txt"
for dependency in swift-asn1 swift-certificates swift-crypto; do
    for file in LICENSE.txt NOTICE.txt; do
        install -m 644 ".build/checkouts/$dependency/$file" "$APP/Contents/Resources/$dependency-$file"
    done
done
for bundle in "$BIN"/swift-crypto_*.bundle; do
    [[ -d "$bundle" ]] || continue
    ditto --norsrc --noextattr "$bundle" "$APP/Contents/Resources/$(basename "$bundle")"
done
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
sign_code() {
    local path=$1
    shift
    codesign --force --sign "$identity" --options runtime --timestamp=none "$@" "$path"
    if [[ $identity == "$personal_cert" ]]; then
        codesign --verify --strict -R="anchor apple generic and certificate leaf = H\"$personal_cert\" and certificate leaf[subject.OU] = \"$personal_team\"" "$path"
    fi
}
if [[ $identity != - ]]; then
    # Sign inside out so hardened runtime can load Sparkle without weakening
    # library validation. Never modify SwiftPM's original framework.
    sparkle="$APP/Contents/Frameworks/Sparkle.framework"
    version="$sparkle/Versions/Current"
    sign_code "$version/XPCServices/Downloader.xpc"
    sign_code "$version/XPCServices/Installer.xpc"
    sign_code "$version/Autoupdate" --identifier org.sparkle-project.Sparkle.Autoupdate
    sign_code "$version/Updater.app"
    sign_code "$sparkle"
    sign_code "$APP"
else
    codesign --force --sign - --timestamp=none "$APP"
fi
codesign --verify --deep --strict "$APP"
mkdir -p build
# Never merge a previous build's icon resources into the newly signed bundle.
DEST="build/唤邻.app"
if [[ -e "$DEST" ]]; then
    [[ ! -L "$DEST" && "$(plutil -extract CFBundleIdentifier raw "$DEST/Contents/Info.plist")" == "$(plutil -extract CFBundleIdentifier raw "$PLIST")" ]]
    mv "$DEST" "$STAGE/previous.app"
fi
ditto --norsrc "$APP" "$DEST"
# Mark Chinese paths as UTF-8 explicitly so both Finder and Homebrew see 唤邻.app.
LC_ALL=en_US.UTF-8 /usr/bin/tar --no-mac-metadata --format zip --options zip:hdrcharset=UTF-8 \
    -cf "$STAGE/OneLink.zip" -C "$STAGE" "唤邻.app"
# File providers may add FinderInfo to the working copy. Verify the actual
# installable archive after a round trip in the same clean staging directory.
ditto -x -k "$STAGE/OneLink.zip" "$STAGE/check"
codesign --verify --deep --strict "$STAGE/check/唤邻.app"
/usr/bin/unzip -qq "$STAGE/OneLink.zip" -d "$STAGE/unzip"
codesign --verify --deep --strict "$STAGE/unzip/唤邻.app"
mv "$STAGE/OneLink.zip" "build/OneLink.zip"
codesign --verify "build/唤邻.app"
echo "$PWD/build/唤邻.app"
