#!/bin/sh
# 卸载应用、命令行软链接与开机启动项。不会删除数据文件。
set -eu

APP_DST="$HOME/Applications/进度备忘录.app"
LINK="$HOME/.local/bin/jindu"
AGENT="$HOME/Library/LaunchAgents/com.jindu.memo.plist"
UID_NUM="$(id -u)"

launchctl bootout "gui/$UID_NUM/com.jindu.memo" 2>/dev/null || true
rm -f "$AGENT"
rm -f "$LINK"
rm -rf "$APP_DST"
echo "已卸载。进度数据保留在 ~/Library/Application Support/进度备忘录/（本脚本未删除）。"
