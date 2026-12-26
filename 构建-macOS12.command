#!/bin/bash
#
# Mac小助手 · macOS 12 构建入口
#
# 用法：
#   ./构建-macOS12.command            # 默认 release + 本机架构（最快）
#   ./构建-macOS12.command universal  # 出 x86_64 + arm64 通用包
#   ./构建-macOS12.command debug      # 调试构建，保留符号便于定位崩溃
#
# 前置：Xcode 14.2（macOS 12 上能装的最高版本），命令行工具已指向它。
#
set -uo pipefail
cd "$(dirname "$0")" || exit 1

CONFIG_ARG="${1:-release}"
case "$CONFIG_ARG" in
  universal) BUILD_CONFIG="release"; ARCH_MODE="universal" ;;
  debug)     BUILD_CONFIG="debug";   ARCH_MODE="native" ;;
  release|"") BUILD_CONFIG="release"; ARCH_MODE="native" ;;
  *) echo "未知参数：$CONFIG_ARG（可选 release | universal | debug）" >&2; exit 1 ;;
esac

echo "=============================================="
echo " Mac小助手 · macOS 12 移植版构建"
echo "=============================================="
sw_vers
echo

if ! xcode-select -p >/dev/null 2>&1; then
  echo "❌ 没有找到 Xcode 命令行工具。"
  echo "   请安装 Xcode 14.2，然后执行："
  echo "   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  exit 1
fi

SWIFT_LINE="$(swift --version 2>&1 | head -n 1)"
SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || echo '未知')"
XCODE_PATH="$(xcode-select -p)"
echo "Xcode：      $XCODE_PATH"
echo "Swift：      $SWIFT_LINE"
echo "macOS SDK：  $SDK_VERSION"
echo

case "$SDK_VERSION" in
  13.*|12.*) ;;
  *)
    echo "⚠️  当前 SDK 是 $SDK_VERSION。本移植版是按 Xcode 14 的 13.x SDK 调的；"
    echo "    用 Xcode 15+（14.x/15.x SDK）也能编，但会走不到 macOS 26 那几条 #if 分支，属正常。"
    echo
    ;;
esac

if [[ ! -f build_app.sh ]]; then
  echo "❌ 当前目录没有 build_app.sh，请在解压后的工程根目录运行本脚本。"
  exit 1
fi

chmod +x build_app.sh 2>/dev/null

echo "==> 开始构建（$BUILD_CONFIG / $ARCH_MODE），完整日志写入 build.log"
echo

./build_app.sh "$BUILD_CONFIG" "$ARCH_MODE" 2>&1 | tee build.log
STATUS=${PIPESTATUS[0]}

echo
if [[ "$STATUS" -ne 0 ]]; then
  echo "=============================================="
  echo " ❌ 构建失败（退出码 $STATUS）"
  echo "=============================================="
  echo "完整日志：$(pwd)/build.log"
  echo
  echo "把 build.log 里第一条 error: 前后的内容发给我，我按报错改。"
  exit "$STATUS"
fi

echo "=============================================="
echo " ✅ 构建成功"
echo "=============================================="
if [[ -d "dist/Mac小助手.app" ]]; then
  echo "产物：$(pwd)/dist/Mac小助手.app"
  echo
  echo "首次打开若被系统拦截（未公证）："
  echo "  打开一次 → 系统设置 → 隐私与安全性 → 仍要打开"
  open dist 2>/dev/null || true
fi
