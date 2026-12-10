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

# 发布前先验场景：导出不检查脚本，语法错的包照样能打出来，装到手机上就是
# 空白场景。逐个用无头模式加载主要场景，出现 SCRIPT ERROR 就停下，不开新版本。
echo "--- 场景自检 ---"
CHECK_FAIL=0
for SCENE in menu/main_menu.tscn roll/roll.tscn sandbox/sandbox.tscn player/player.tscn; do
  [ -f "$SCENE" ] || continue
  OUT=$(timeout 60 "$GODOT" --headless --path . --quit-after 30 "$SCENE" 2>&1)
  if echo "$OUT" | grep -q "SCRIPT ERROR"; then
    echo "FAIL  $SCENE"
    echo "$OUT" | grep -A1 "SCRIPT ERROR" | head -12
    CHECK_FAIL=1
  else
    echo "OK    $SCENE"
  fi
done
if [ "$CHECK_FAIL" != "0" ]; then
  echo "自检未通过：已停在打包之前，没有生成新包。"
  exit 1
fi

rm -rf pub && mkdir -p pub
"$GODOT" --headless --path . --export-release "$PRESET" pub/index.html 2>&1 | tail -3

# 图标：iOS 加到主屏用的是 apple-touch-icon，必须是不透明正方形
if [ -f branding/apple-touch-icon.png ]; then
  cp branding/apple-touch-icon.png pub/index.apple-touch-icon.png
  [ -f branding/icon_192.png ] && cp branding/icon_192.png pub/index.icon.png
  echo "图标: 已用 branding/apple-touch-icon.png 覆盖"
fi

# iOS Safari 冷启动时工具栏就位晚于引擎测量窗口，画布会短一截（顶部黑边）。
# 注入一段按 visualViewport 重新测量的脚本，否则每次导出都会被 Godot 覆盖。
python3 - "$PWD/pub/index.html" <<'PYEOF'
import sys
path = sys.argv[1]
html = open(path).read()
marker = 'id="ios-fit"'
if marker in html:
    raise SystemExit(0)
head = '<style id="ios-fit">\nhtml, body { height: 100%; overflow: hidden; background: #000; }\n#canvas { position: fixed !important; left: 0 !important; top: 0 !important; width: 100% !important; height: 100% !important; display: block; }\n</style>\n<script>\n(function () {\n  function fit() {\n    var c = document.getElementById(\'canvas\');\n    if (!c) return;\n    var vv = window.visualViewport;\n    var w = Math.round(vv && vv.width ? vv.width : window.innerWidth);\n    var h = Math.round(vv && vv.height ? vv.height : window.innerHeight);\n    c.style.width = w + \'px\'; c.style.height = h + \'px\';\n    window.dispatchEvent(new Event(\'resize\'));\n  }\n  window.addEventListener(\'load\', function () { fit(); [50,150,400,900,1600,2600,4000].forEach(function (t) { setTimeout(fit, t); }); });\n  window.addEventListener(\'resize\', fit);\n  window.addEventListener(\'orientationchange\', fit);\n  window.addEventListener(\'pageshow\', fit);\n  document.addEventListener(\'visibilitychange\', fit);\n  if (window.visualViewport) window.visualViewport.addEventListener(\'resize\', fit);\n})();\n</script>\n'
html = html.replace('</head>', head + '</head>', 1)
html = html.replace('initial-scale=1.0"', 'initial-scale=1.0, viewport-fit=cover"', 1)
open(path, 'w').write(html)
print("iOS 视口适配: 已注入")
PYEOF

echo "--- 体积 ---"
sz() { stat -c%s "$1" 2>/dev/null || stat -f%z "$1"; }
for f in pub/index.pck pub/index.wasm; do
  [ -f "$f" ] && awk -v n="$(basename "$f")" -v b="$(sz "$f")" 'BEGIN{printf "%-14s %6.1f MB\n", n, b/1048576}'
done
TMPZ=$(mktemp -d)
( cd pub && zip -qr "$TMPZ/p.zip" . )
awk -v b="$(sz "$TMPZ/p.zip")" 'BEGIN{printf "%-14s %6.1f MB  (豆包 deploy 上限 50 MiB)\n", "zip", b/1048576}'
rm -rf "$TMPZ"
