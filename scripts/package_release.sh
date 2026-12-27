#!/bin/bash
# 版本由应用提供。传入发布标签时，拒绝将不同版本的应用打包到该标签下。
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -gt 1 || ( $# -eq 1 && ! $1 =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ) ]]; then
    echo "用法：$0 [vX.Y.Z]" >&2
    exit 2
fi

./build.sh
app=build/NodeBar.app
plist="$app/Contents/Info.plist"
plutil -lint "$plist"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$plist")"
expected="${1:-$version}"
if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || $version != "${expected#v}" ]]; then
    echo "应用版本 $version 与预期版本 $expected 不符" >&2
    exit 1
fi
if [[ "$(lipo -archs "$app/Contents/MacOS/NodeBar")" != arm64 ]]; then
    echo "发布包需要 arm64 可执行文件" >&2
    exit 1
fi
codesign --verify --strict --verbose=2 "$app"

mkdir -p dist
work="$(mktemp -d dist/.package.XXXXXXXX)"
trap 'rm -rf "$work"' EXIT
archive="NodeBar-v$version-arm64.zip"
ditto -c -k --keepParent --norsrc --noextattr --noacl "$app" "$work/$archive"
(
    cd "$work"
    shasum -a 256 "$archive" > "$archive.sha256"
    shasum -a 256 -c "$archive.sha256"
)
mv "$work/$archive" "$work/$archive.sha256" dist/
echo "发布文件：dist/$archive 和 dist/$archive.sha256"
cat "dist/$archive.sha256"
