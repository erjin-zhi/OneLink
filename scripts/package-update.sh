#!/bin/bash
# Package the exact archive verified by build.sh. Nothing is uploaded here.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build.sh --release

tools=.build/artifacts/sparkle/Sparkle/bin
plist=Resources/Info.plist
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
build=$(plutil -extract CFBundleVersion raw "$plist")
account=$(plutil -extract CFBundleIdentifier raw "$plist")
repo=https://github.com/erjin-zhi/OneLink
prefix="$repo/releases/download/v$version/"
[[ "$(plutil -extract SUFeedURL raw "$plist")" == "$repo/releases/latest/download/appcast.xml" ]]
[[ -s "docs/releases/v$version.md" ]] || { echo "缺少本版更新说明。" >&2; exit 1; }
if [[ "$("$tools/generate_keys" --account "$account" -p)" != "$(plutil -extract SUPublicEDKey raw "$plist")" ]]; then
    echo "唤邻的更新公钥与签名密钥不匹配，已停止打包。" >&2
    exit 1
fi

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
arch=$(lipo -archs build/唤邻.app/Contents/MacOS/OneLink)
[[ "$arch" == arm64 ]] || { echo "公开更新包需要 arm64 构建" >&2; exit 1; }
zip="OneLink-v$version-macOS-$arch.zip"
cp build/OneLink.zip "$stage/$zip"
cp "docs/releases/v$version.md" "$stage/${zip%.zip}.md"
"$tools/generate_appcast" --account "$account" --download-url-prefix "$prefix" \
    --link "$repo/releases/tag/v$version" --embed-release-notes --maximum-deltas 0 "$stage"
feed="$stage/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$feed"
read_feed() { xmllint --xpath "string(/rss/channel/$1)" "$feed"; }
[[ "$(read_feed '*[local-name()="bundleIdentifier"]')" == "$account" ]]
[[ "$(read_feed 'item/*[local-name()="version"]')" == "$build" ]]
[[ "$(read_feed 'item/*[local-name()="shortVersionString"]')" == "$version" ]]
[[ "$(read_feed 'item/enclosure/@url')" == "$prefix$zip" ]]
[[ "$(read_feed 'item/enclosure/@length')" == "$(stat -f %z "$stage/$zip")" ]]
signature=$(read_feed 'item/enclosure/@*[local-name()="edSignature"]')
"$tools/sign_update" --account "$account" --verify "$stage/$zip" "$signature"
(cd "$stage" && shasum -a 256 "$zip" > "$zip.sha256")

out="build/releases/v$version"
mkdir -p "$out"
cp "$stage/$zip" "$stage/$zip.sha256" "$feed" "$out/"
printf '%s\n' "$out/$zip" "$out/$zip.sha256" "$out/appcast.xml"
