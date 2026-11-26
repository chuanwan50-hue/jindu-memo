#!/bin/sh
# 使用 macOS 自带命令行工具编译悬浮窗应用与命令行工具。无需 Xcode，零第三方依赖。
set -eu
cd "$(dirname "$0")"

SDK="$(xcrun --show-sdk-path)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macosx14.0"
OUT="build"
APP="$OUT/进度备忘录.app"
MACOS="$APP/Contents/MacOS"
RES="$APP/Contents/Resources"

rm -rf "$APP"
mkdir -p "$MACOS" "$RES" "$OUT"

FLAGS=(
  -sdk "$SDK"
  -target "$TARGET"
  -O
  -module-cache-path "$OUT/ModuleCache"
)

echo "编译悬浮窗（$TARGET）…"
xcrun swiftc "${FLAGS[@]}" \
  -framework AppKit -framework SwiftUI \
  Sources/Store.swift Sources/CLI.swift Sources/Kouling.swift Sources/AppMain.swift Sources/main.swift \
  -o "$MACOS/进度备忘录"

echo "编译命令行工具 jindu…"
cat > "$OUT/cli-entry.swift" <<'EOF'
@main
enum JinduMain {
    static func main() {
        cliMain()
    }
}
EOF
xcrun swiftc "${FLAGS[@]}" -parse-as-library \
  -framework Foundation \
  Sources/Store.swift Sources/CLI.swift "$OUT/cli-entry.swift" \
  -o "$OUT/jindu"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>进度备忘录</string>
  <key>CFBundleIdentifier</key><string>com.jindu.memo</string>
  <key>CFBundleName</key><string>进度备忘录</string>
  <key>CFBundleDisplayName</key><string>进度备忘录</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

if [ -f "Resources/AppIcon.icns" ]; then
  cp Resources/AppIcon.icns "$RES/"
fi
if [ -f "Resources/menubar.png" ]; then
  cp Resources/menubar.png "$RES/"
fi

echo "本机临时签名…"
codesign --force --sign - "$MACOS/进度备忘录"
codesign --force --sign - "$OUT/jindu"
codesign --force --sign - "$APP"

echo "编译完成：$APP"
echo "命令行工具：$OUT/jindu"
