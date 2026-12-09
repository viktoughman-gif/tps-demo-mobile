#!/usr/bin/env bash
# 导出 Godot Web 包并报告体积。用法: pack_web.sh [项目目录] [预设名]
set -euo pipefail

PROJECT="${1:-}"
PRESET="${2:-Web}"

if [ -z "$PROJECT" ]; then
  for c in "$HOME/tps-demo" "$HOME/Documents/Godot/tps-demo"; do
    [ -f "$c/project.godot" ] && PROJECT="$c" && break
  done
fi
[ -f "$PROJECT/project.godot" ] || { echo "找不到 Godot 工程，请把目录作为第一个参数传入"; exit 1; }

# 找 godot 可执行
GODOT="${GODOT_BIN:-}"
if [ -z "$GODOT" ]; then
  for c in "$HOME/tools"/Godot_v4*-stable_linux.x86_64 /Applications/Godot.app/Contents/MacOS/Godot "$HOME/Applications/Godot.app/Contents/MacOS/Godot"; do
    [ -x "$c" ] && GODOT="$c" && break
  done
fi
[ -x "${GODOT:-}" ] || { echo "找不到 Godot 可执行文件，设置 GODOT_BIN"; exit 1; }

cd "$PROJECT"

# 剔除清单必须覆盖云端 pck 里已有的大件
grep -q "level/geometry" export_presets.cfg || echo "警告: exclude_filter 里没有 level/geometry/*，pck 会过大"

rm -rf pub && mkdir -p pub
"$GODOT" --headless --path . --export-release "$PRESET" pub/index.html 2>&1 | tail -3

echo "--- 体积 ---"
sz() { stat -c%s "$1" 2>/dev/null || stat -f%z "$1"; }
for f in pub/index.pck pub/index.wasm; do
  [ -f "$f" ] && awk -v n="$(basename "$f")" -v b="$(sz "$f")" 'BEGIN{printf "%-14s %6.1f MB\n", n, b/1048576}'
done
TMPZ=$(mktemp -d)
( cd pub && zip -qr "$TMPZ/p.zip" . )
awk -v b="$(sz "$TMPZ/p.zip")" 'BEGIN{printf "%-14s %6.1f MB  (豆包 deploy 上限 50 MiB)\n", "zip", b/1048576}'
rm -rf "$TMPZ"
