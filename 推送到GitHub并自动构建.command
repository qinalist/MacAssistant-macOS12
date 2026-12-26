#!/bin/bash
#
# 一键：把本工程推到你自己的 GitHub，触发 macOS 构建，等结果，把产物拉回本地。
#
# 用法：
#   ./推送到GitHub并自动构建.command                # 默认建 public 仓库 MacAssistant-macOS12
#   ./推送到GitHub并自动构建.command 我的仓库名 private
#
# 前置：装了 git 和 gh（GitHub CLI）。没装 gh 的话先执行：
#   brew install gh        （没有 Homebrew 就去 https://cli.github.com 下 pkg 安装包）
# 第一次运行会要求你在浏览器里登录 GitHub（gh auth login），之后就不用再登。
#
set -uo pipefail
cd "$(dirname "$0")" || exit 1

REPO_NAME="${1:-MacAssistant-macOS12}"
VISIBILITY="${2:-public}"

echo "=============================================="
echo " 推送到 GitHub 并自动构建"
echo " 仓库名：$REPO_NAME（$VISIBILITY）"
echo "=============================================="
echo

# ---------- 1. 依赖检查 ----------
if ! command -v git >/dev/null 2>&1; then
  echo "❌ 找不到 git。先装 Xcode 命令行工具：xcode-select --install"
  exit 1
fi

if ! command -v gh >/dev/null 2>&1; then
  echo "❌ 找不到 GitHub CLI（gh）。"
  echo
  echo "   在终端执行下面任一方式安装："
  echo "     brew install gh"
  echo "   或者下载安装包：https://cli.github.com"
  echo
  echo "   装完重新双击本脚本即可。"
  exit 1
fi

# ---------- 2. 登录检查 ----------
if ! gh auth status >/dev/null 2>&1; then
  echo "==> 需要先登录 GitHub（会打开浏览器给一个 8 位码，粘进去授权即可）"
  gh auth login --hostname github.com --git-protocol https --web || {
    echo "❌ 登录没有完成，重新运行本脚本再试。"
    exit 1
  }
fi

ACCOUNT="$(gh api user --jq .login 2>/dev/null)"
echo "==> 已登录：${ACCOUNT:-未知账号}"
echo

# ---------- 3. 本地提交 ----------
if [[ ! -d .git ]]; then
  echo "==> 初始化 git 仓库"
  git init -q
  git branch -M main 2>/dev/null || true
fi

git config user.name  >/dev/null 2>&1 || git config user.name  "$(whoami)"
git config user.email >/dev/null 2>&1 || git config user.email "$(whoami)@localhost"

# 构建产物不进仓库（保留原 .gitignore，只追加缺失的条目）
for pattern in "/.build/" "/dist/" "*.log" "/产物/" ".DS_Store"; do
  if [[ ! -f .gitignore ]] || ! grep -qxF "$pattern" .gitignore; then
    echo "$pattern" >> .gitignore
  fi
done

echo "==> 提交代码"
git add -A
git commit -q -m "Mac小助手：移植到 macOS 12（部署目标 12.0，Intel/Apple Silicon 可编译）" \
  || echo "（没有新改动，跳过提交）"
echo

# ---------- 4. 建仓库 / 推送 ----------
if git remote get-url origin >/dev/null 2>&1; then
  echo "==> 已有 origin，直接推送"
  REMOTE_URL="$(git remote get-url origin)"
else
  echo "==> 在 GitHub 上创建仓库 $REPO_NAME 并推送"
  if ! gh repo create "$REPO_NAME" "--$VISIBILITY" --source=. --remote=origin --push \
        --description "Mac小助手 macOS 12 移植版（GPL-3.0，基于 iosrxwy/MacAssistant）"; then
    echo
    echo "❌ 建库或推送失败。常见原因：同名仓库已存在。"
    echo "   换个名字再跑：./推送到GitHub并自动构建.command 另一个名字"
    exit 1
  fi
  REMOTE_URL="https://github.com/$ACCOUNT/$REPO_NAME"
fi

echo
echo "仓库地址：$REMOTE_URL"
echo

# 确保 main 分支已推上去
git push -u origin main >/dev/null 2>&1 || git push -u origin HEAD >/dev/null 2>&1

# ---------- 5. 等构建 ----------
echo "==> 等待 Actions 触发…"
RUN_ID=""
for i in $(seq 1 20); do
  sleep 6
  RUN_ID="$(gh run list --workflow ci.yml --limit 1 --json databaseId --jq '.[0].databaseId' 2>/dev/null)"
  [[ -n "$RUN_ID" && "$RUN_ID" != "null" ]] && break
done

if [[ -z "$RUN_ID" || "$RUN_ID" == "null" ]]; then
  echo "⚠️  没等到构建记录。打开网页看：$REMOTE_URL/actions"
  exit 0
fi

echo "==> 构建已开始（run $RUN_ID），打开网页看：$REMOTE_URL/actions/runs/$RUN_ID"
echo "    本地同时跟踪进度，Intel 任务大约 5–12 分钟…"
echo

gh run watch "$RUN_ID" --interval 20 >/dev/null 2>&1
STATUS="$(gh run view "$RUN_ID" --json conclusion --jq .conclusion 2>/dev/null)"
echo "构建结论：${STATUS:-未知}"
echo

# ---------- 6. 拉产物 / 报错 ----------
mkdir -p 产物
if [[ "$STATUS" == "success" ]]; then
  echo "==> 下载产物到 ./产物"
  gh run download "$RUN_ID" -n MacAssistant-macOS12-intel -D 产物 2>/dev/null \
    && echo "✅ 已下载：$(pwd)/产物/Mac小助手-macOS12-intel.zip" \
    || echo "⚠️  产物下载失败，去网页手动下载：$REMOTE_URL/actions/runs/$RUN_ID"
  echo
  echo "把这个 zip 解压，里面就是 Mac小助手.app，直接双击运行（首次可能要去"
  echo "「系统设置 → 隐私与安全性 → 仍要打开」放行一次）。"
  open 产物 2>/dev/null || true
else
  echo "==> 构建失败，拉取日志"
  gh run download "$RUN_ID" -n build-log-intel -D 产物 2>/dev/null
  if [[ -f 产物/build.log ]]; then
    echo
    echo "---------------- 第一条 error: 前后 ----------------"
    awk '/error:/ { if (found == 0) found = NR }
         { line[NR] = $0 }
         END {
           if (found == 0) {
             start = NR - 39; if (start < 1) start = 1
             for (i = start; i <= NR; i++) print line[i]
           } else {
             start = found - 12; if (start < 1) start = 1
             end = found + 18;   if (end > NR) end = NR
             for (i = start; i <= end; i++) print line[i]
           }
         }' 产物/build.log
    echo "---------------------------------------------------"
    echo
    echo "日志已存：$(pwd)/产物/build.log"
  fi
  echo
  echo "网页：$REMOTE_URL/actions/runs/$RUN_ID"
fi
