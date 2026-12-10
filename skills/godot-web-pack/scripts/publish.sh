#!/usr/bin/env bash
# 发布 pub/ 到豆包应用并轮询到 finished。用法: publish.sh <app_id> [项目目录]
# 不传 app_id 则新建应用。
set -euo pipefail

APP_ID="${1:-}"
PROJECT="${2:-}"
if [ -z "$PROJECT" ]; then
  for c in "$HOME/tps-demo" "$HOME/Documents/Godot/tps-demo"; do
    [ -f "$c/project.godot" ] && PROJECT="$c" && break
  done
fi
[ -d "$PROJECT/pub" ] || { echo "先跑 pack_web.sh"; exit 1; }

# 找 lark-cli
CLI="${LARK_CLI:-}"
if [ -z "$CLI" ]; then
  for c in "$(command -v lark-cli 2>/dev/null || true)" "$HOME/vm/resource-loader/bin/lark-cli"; do
    [ -n "$c" ] && [ -x "$c" ] && CLI="$c" && break
  done
fi
[ -n "${CLI:-}" ] || { echo "找不到 lark-cli，设置 LARK_CLI"; exit 1; }

cd "$PROJECT"
ARGS=(apps +deploy --dir pub)
[ -n "$APP_ID" ] && ARGS+=(--app-id "$APP_ID")

OUT=$("$CLI" "${ARGS[@]}" 2>&1)
echo "$OUT"
release=$(echo "$OUT" | grep -o '"release_id": "[^"]*"' | head -1 | cut -d'"' -f4)
app=$(echo "$OUT" | grep -o '"app_id": "[^"]*"' | head -1 | cut -d'"' -f4)
[ -n "$release" ] || exit 1

for i in $(seq 1 20); do
  sleep 10
  R=$("$CLI" apps +release-get --app-id "$app" --release-id "$release" 2>&1)
  echo "$R" | grep -q '"status": "finished"' && break
done

echo "$R" | grep -E '"online_url"|"status"'

# --- GitHub 同步（每次发布后必须执行）----------------------------------------
# 线上包和仓库必须一致：发布完成后立即把工作区里已改过的源码提交并推送。
# pub/ 是导出产物，永远不进仓库；提交信息带上本次 release_id 便于回溯。
sync_github() {
  git -C "$PROJECT" rev-parse --git-dir >/dev/null 2>&1 || return 0
  git -C "$PROJECT" remote get-url origin >/dev/null 2>&1 || return 0
  git -C "$PROJECT" add -A -- . ':!pub' ':!.godot' >/dev/null 2>&1 || true
  if ! git -C "$PROJECT" diff --cached --quiet; then
    git -C "$PROJECT" -c user.name="tps" -c user.email="tps@local" \
      commit -q -m "publish ${release}: sync source" || true
  fi
  if git -C "$PROJECT" rev-parse --git-dir >/dev/null 2>&1; then
    if git -C "$PROJECT" push -q origin HEAD 2>/tmp/ghpush.err; then
      echo "GitHub: pushed $(git -C "$PROJECT" log --oneline -1)"
    else
      echo "GitHub: push 失败（凭证或网络），源码已在本地提交"
      tail -2 /tmp/ghpush.err || true
    fi
  fi
}
sync_github
