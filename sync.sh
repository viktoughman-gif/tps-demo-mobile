#!/usr/bin/env bash
# 把云端（vm 环境）通过 GitHub 推上来的改动同步到这台 Mac。
#   bash sync.sh        # 只看差多少，不动工作区
#   bash sync.sh -y     # 自动 stash 本地改动 -> 快进到 origin/main
set -euo pipefail
cd "$(dirname "$0")"

git fetch origin --prune
LOCAL=$(git rev-parse --short HEAD)
REMOTE=$(git rev-parse --short origin/main)
echo "本地 HEAD : $LOCAL  ($(git log -1 --format=%s))"
echo "云端 main : $REMOTE  ($(git log -1 origin/main --format=%s 2>/dev/null || echo '取不到'))"

if [ "$LOCAL" = "$REMOTE" ]; then
  echo "已经是最新，无需同步。"
else
  echo
  echo "落后的提交："
  git log --oneline "$LOCAL"..origin/main 2>/dev/null | head -20 || true
fi

if [ "$LOCAL" = "$REMOTE" ]; then
  exit 0
fi

INCOMING=$(git rev-list --count "$LOCAL"..origin/main 2>/dev/null || echo 0)
if [ "$INCOMING" = "0" ]; then
  echo
  echo "本地有云端没有的提交（该从这边发上去）："
  git log --oneline origin/main.."$LOCAL" | head -20
  exit 0
fi

if [ "${1:-}" = "-y" ]; then
  echo
  echo "--- 暂存本地改动并快进 ---"
  git stash push -u -m "sync auto-stash $(date +%s)" >/dev/null 2>&1 || true
  git pull --ff-only origin main
  echo "已同步到 $(git rev-parse --short HEAD)。本地改动在 stash 里（git stash list 可查）。"
else
  echo
  echo "要真的拉下来：bash sync.sh -y"
fi
