#!/bin/sh
# 将编译好的 app 安装到 ~/Applications，将 jindu 链接到 ~/.local/bin，并配置开机自启。
# 支持重复运行，不会触碰已有进度数据文件。
set -eu
cd "$(dirname "$0")"

if [ ! -d "build/进度备忘录.app" ] || [ ! -x "build/jindu" ]; then
  echo "尚未编译，请先运行：sh build.sh" >&2
  exit 1
fi

APP_DST="$HOME/Applications/进度备忘录.app"
BIN_DIR="$HOME/.local/bin"
LINK="$BIN_DIR/jindu"
AGENT_DIR="$HOME/Library/LaunchAgents"
AGENT="$AGENT_DIR/com.jindu.memo.plist"
SRC="$(pwd)/build/进度备忘录.app"

mkdir -p "$HOME/Applications" "$BIN_DIR" "$AGENT_DIR"
rm -rf "$APP_DST"
cp -R "$SRC" "$APP_DST"
ln -sfn "$(pwd)/build/jindu" "$LINK"

cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.jindu.memo</string>
  <key>RunAtLoad</key><true/>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/open</string>
    <string>-a</string>
    <string>$APP_DST</string>
  </array>
</dict>
</plist>
PLIST

UID_NUM="$(id -u)"
launchctl bootout "gui/$UID_NUM/com.jindu.memo" 2>/dev/null || true
launchctl bootstrap "gui/$UID_NUM" "$AGENT"

open -a "$APP_DST"
echo "应用已安装：$APP_DST"
echo "命令已链接：$LINK"
echo "开机启动项：$AGENT"

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *)
    echo ""
    echo "提示：$BIN_DIR 当前不在 PATH 中。如需直接在终端和 AI 里运行 jindu，请将下面这行加入 ~/.zshrc："
    echo "  export PATH=\"\$HOME/.local/bin:\$PATH\""
    ;;
esac
