#!/bin/bash
# Mac 小助手 · macOS 12 移植版 —— 一键安装 / 放行 / 启动 / 自检
#
# 用法（任选，都只需要双击一次）：
#   把本文件和 .dmg（推荐）/ .tar.gz / .zip 放在同一个文件夹（例如「下载」），双击本文件。
#   双击没反应 → 终端里执行：  bash ~/Downloads/一键放行并打开.command
#
# 它做的事：
#   1. 找到安装包（.dmg / .tar.gz / .zip / 已解压的 .app），解压取出 App；
#   2. 把 App 复制到 ~/Applications —— 摆脱 App Translocation（「下载」里的 App 会被
#      macOS 复制到随机只读路径运行，那是最容易出奇怪资源错误的环境）；
#   3. 清除 com.apple.quarantine（Gatekeeper「Apple 无法检查…」的根因）；
#   4. 只在校验不过时本地 ad-hoc 重签；
#   5. 检查两个资源 bundle 是否完整（崩溃日志里 "unable to find bundle named …" 的根因）；
#   6. 启动 App，等 6 秒确认没崩；崩了就直接把最新崩溃日志的路径和关键几行打出来。
set -uo pipefail
cd "$(dirname "$0")" || exit 1

APP_NAME="Mac小助手.app"
DEST_DIR="$HOME/Applications"
DEST_APP="$DEST_DIR/$APP_NAME"
TMP_DIR="$(mktemp -d /tmp/ma-install.XXXXXX)"
MOUNT=""
CRASH_DIR="$HOME/Library/Logs/DiagnosticReports"

say()  { printf "\033[1;36m==> %s\033[0m\n" "$*"; }
ok()   { printf "\033[1;32m  ✔ %s\033[0m\n" "$*"; }
warn() { printf "\033[1;33m[!] %s\033[0m\n" "$*"; }
die()  { printf "\033[1;31m[✗] %s\033[0m\n" "$*"; pause_exit 1; }
pause_exit() { read -r -p "按回车关闭这个窗口…" _; cleanup; exit "${1:-0}"; }

cleanup() {
  [ -n "$MOUNT" ] && hdiutil detach "$MOUNT" -quiet 2>/dev/null
  rm -rf "$TMP_DIR" 2>/dev/null
}
trap cleanup EXIT

# ---------------------------------------------------------------- 1) 取 App
STAGE="$TMP_DIR/app"
mkdir -p "$STAGE"
FOUND=""

# 1a. 已经解压好的
if [ -d "$PWD/$APP_NAME" ]; then
  say "发现已解压的 $APP_NAME，直接使用"
  cp -R "$PWD/$APP_NAME" "$STAGE/" && FOUND="$STAGE/$APP_NAME"
fi

# 1b. .dmg（结构最完整，优先）
if [ -z "$FOUND" ]; then
  DMG="$(ls -1t Mac小助手-macOS12-*.dmg 2>/dev/null | head -n 1)"
  if [ -n "$DMG" ]; then
    say "挂载 $DMG"
    MOUNT="$TMP_DIR/mnt"; mkdir -p "$MOUNT"
    if hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MOUNT" -quiet; then
      if [ -d "$MOUNT/$APP_NAME" ]; then
        cp -R "$MOUNT/$APP_NAME" "$STAGE/" && FOUND="$STAGE/$APP_NAME"
        ok "已从 dmg 取出 App"
      fi
    else
      warn "dmg 挂载失败，继续尝试其他安装包"
      MOUNT=""
    fi
  fi
fi

# 1c. .tar.gz（保留权限与嵌套目录，比 zip 稳）
if [ -z "$FOUND" ]; then
  TGZ="$(ls -1t Mac小助手-macOS12-*.tar.gz 2>/dev/null | head -n 1)"
  if [ -n "$TGZ" ]; then
    say "解压 $TGZ"
    tar -xzf "$TGZ" -C "$STAGE" 2>/dev/null && [ -d "$STAGE/$APP_NAME" ] && FOUND="$STAGE/$APP_NAME"
  fi
fi

# 1d. .zip（最后才用；某些解压工具会丢掉 pkcs7 签名和嵌套 bundle）
if [ -z "$FOUND" ]; then
  ZIP="$(ls -1t Mac小助手-macOS12-*.zip 2>/dev/null | head -n 1)"
  if [ -n "$ZIP" ]; then
    say "解压 $ZIP"
    unzip -oq "$ZIP" -d "$STAGE" 2>/dev/null && [ -d "$STAGE/$APP_NAME" ] && FOUND="$STAGE/$APP_NAME"
  fi
fi

[ -n "$FOUND" ] || die "这个文件夹里没找到 .dmg / .tar.gz / .zip / $APP_NAME。请把安装包和本脚本放在同一个文件夹（例如「下载」）再双击。"

# ---------------------------------------------------------------- 2) 装到 ~/Applications
mkdir -p "$DEST_DIR"
if [ -d "$DEST_APP" ]; then
  say "移除旧版本 $DEST_APP"
  rm -rf "$DEST_APP"
fi
say "复制到 $DEST_APP（脱离 App Translocation）"
cp -R "$FOUND" "$DEST_APP" || die "复制失败"

# ---------------------------------------------------------------- 3) 去隔离
say "清除 com.apple.quarantine"
xattr -cr "$DEST_APP" 2>/dev/null
ok "已清除"

# ---------------------------------------------------------------- 4) 签名
if ! codesign --verify --deep --strict "$DEST_APP" >/dev/null 2>&1; then
  warn "签名校验未通过，正在本地重签（ad-hoc）"
  codesign --force --deep --sign - --preserve-metadata=identifier,entitlements,flags "$DEST_APP" 2>/dev/null \
    || codesign --force --deep --sign - "$DEST_APP" 2>/dev/null \
    || warn "重签失败（不影响已去隔离的 App 启动）"
fi

# ---------------------------------------------------------------- 5) 自检
say "自检"
EXE_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo MacAssistant)"
EXE="$DEST_APP/Contents/MacOS/$EXE_NAME"
[ -x "$EXE" ] && ok "主程序存在：$EXE_NAME（$(lipo -archs "$EXE" 2>/dev/null || echo '?')）" || die "主程序缺失，安装包不完整"
printf "    最低系统：%s\n" "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$DEST_APP/Contents/Info.plist" 2>/dev/null || echo '?')"
printf "    本机系统：%s\n" "$(sw_vers -productVersion)"

RES="$DEST_APP/Contents/Resources"
BUNDLE_BAD=0
for name in MacAssistant_MacAssistant MacAssistant_MacAssistantKit; do
  B="$RES/$name.bundle"
  if [ -d "$B" ]; then
    N="$(find "$B" -type f 2>/dev/null | wc -l | tr -d ' ')"
    if [ "$N" -gt 0 ]; then ok "$name.bundle 完整（$N 个文件）"; else warn "$name.bundle 是空目录"; BUNDLE_BAD=1; fi
  else
    warn "缺少 $name.bundle"; BUNDLE_BAD=1
  fi
done
[ "$BUNDLE_BAD" = "0" ] || warn "资源 bundle 不完整 —— 这原本会让 App 直接崩溃；本版已改成「找不到也继续跑（只是图标缺失）」，但建议改用 .dmg 安装包重装一次。"

# ---------------------------------------------------------------- 6) 启动 + 存活检查
STAMP_FILE="$TMP_DIR/launch.stamp"
touch "$STAMP_FILE"
say "启动"
open -a "$DEST_APP"
sleep 6
if pgrep -f "$EXE" >/dev/null 2>&1; then
  ok "运行正常（进程存活）"
  printf "    菜单栏会出现「Mac 小助手」图标；访达右键菜单需在「系统偏好设置 → 扩展 → 访达扩展」勾选 MacAssistantFinderSync。\n"
  pause_exit 0
fi

warn "进程没存活，可能崩溃了。正在找崩溃日志…"
NEWEST="$(find "$CRASH_DIR" -name 'MacAssistant*.ips' -newer "$STAMP_FILE" 2>/dev/null | head -n 1)"
if [ -n "$NEWEST" ]; then
  printf "\n崩溃日志：%s\n" "$NEWEST"
  printf "关键几行：\n"
  grep -E 'exception|termination|"reason"|unable to find bundle|fatal|Assertion' "$NEWEST" 2>/dev/null | head -n 12 | sed 's/^/    /'
  printf "\n把这个文件发给我即可：%s\n" "$NEWEST"
else
  printf "没找到新的崩溃日志。可以手动打开「控制台」→ 崩溃报告 查看。\n"
fi
pause_exit 1
