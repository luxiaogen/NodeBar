#!/bin/bash
# 构建 NodeBar.app —— 一个用于查看 Tailscale 打洞/RustDesk 直连状态的菜单栏程序。
# 仅依赖 Xcode Command Line Tools（无需完整 Xcode）。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="NodeBar"
DISPLAY_NAME="NodeBar"
BUNDLE_ID="com.luxiaogen.nodebar"
BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
BIN="$APP_DIR/Contents/MacOS/$APP_NAME"

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

plutil -lint "$ROOT/Resources/en.lproj/Localizable.strings"
cp -R "$ROOT/Resources/en.lproj" "$APP_DIR/Contents/Resources/"

# 应用图标（由 tools/make_icon.py 生成；缺失时跳过，不影响构建）
ICON_SRC="$ROOT/Resources/AppIcon.icns"
if [ -f "$ICON_SRC" ]; then
  cp "$ICON_SRC" "$APP_DIR/Contents/Resources/AppIcon.icns"
else
  echo "   (未找到 $ICON_SRC，跳过图标；可先运行 tools/make_icon.py)"
fi

echo "==> 编译 Swift 源码"
swiftc \
  -swift-version 5 \
  -O \
  -target arm64-apple-macos13.0 \
  -framework Cocoa \
  -framework SwiftUI \
  -o "$BIN" \
  "$ROOT"/Sources/*.swift

echo "==> 生成 Info.plist"
cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh-Hans</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh-Hans</string>
        <string>en</string>
    </array>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$DISPLAY_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.10.0</string>
    <key>CFBundleVersion</key>
    <string>12</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "==> 临时签名"
codesign --force --sign - "$APP_DIR"

echo "==> 完成：$APP_DIR"
echo "    运行：open \"$APP_DIR\""
