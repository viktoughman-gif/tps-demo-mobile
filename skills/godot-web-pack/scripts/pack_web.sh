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
head = '<style id="ios-fit">\nhtml, body { position: fixed; inset: 0; width: 100%; height: 100%; overflow: hidden; background: #000; overscroll-behavior: none; }\n#canvas { position: fixed !important; left: 0 !important; top: 0 !important; width: 100% !important; height: 100% !important; display: block; }\n</style>\n<script>\n(function () {\n  var fitting = false;\n  function fit() {\n    if (fitting) return;\n    fitting = true;\n    var c = document.getElementById(\'canvas\');\n    if (!c) { fitting = false; return; }\n    var vv = window.visualViewport;\n    var w = Math.round(vv && vv.width ? vv.width : window.innerWidth);\n    var h = Math.round(vv && vv.height ? vv.height : window.innerHeight);\n    window.scrollTo(0, 0);\n    c.style.width = w + \'px\'; c.style.height = h + \'px\';\n    window.dispatchEvent(new Event(\'resize\'));\n    fitting = false;\n  }\n  window.addEventListener(\'load\', function () { fit(); [50,150,400,900,1600,2600,4000].forEach(function (t) { setTimeout(fit, t); }); });\n  window.addEventListener(\'resize\', fit);\n  window.addEventListener(\'orientationchange\', fit);\n  window.addEventListener(\'pageshow\', fit);\n  document.addEventListener(\'visibilitychange\', fit);\n  if (window.visualViewport) {\n    window.visualViewport.addEventListener(\'resize\', fit);\n    window.visualViewport.addEventListener(\'scroll\', fit);\n  }\n  window.addEventListener(\'scroll\', fit);\n})();\n</script>\n'
html = html.replace('</head>', head + '</head>', 1)
# Home-screen launch: fullscreen with the status bar over the canvas, so Safari's
# toolbar (the thing that shifts the page by a bar's height) is out of the picture.
for name, content in (
    ('apple-mobile-web-app-capable', 'yes'),
    ('mobile-web-app-capable', 'yes'),
    ('apple-mobile-web-app-status-bar-style', 'black-translucent'),
    ('apple-mobile-web-app-title', 'TPS'),
):
    tag = '<meta name="%s" content="%s">' % (name, content)
    if tag not in html:
        html = html.replace('</head>', '\t\t' + tag + '\n\t</head>', 1)
html = html.replace('initial-scale=1.0"', 'initial-scale=1.0, viewport-fit=cover"', 1)
open(path, 'w').write(html)
print("iOS 视口适配: 已注入")
PYEOF

# --- 资源自缓存：绕开平台的临时签名地址 ---------------------------------------
# 平台给每个静态文件返回 302 + 带 t= 和 X-Tos-Expires=600 的临时地址，URL 每次都变，
# 浏览器 HTTP 缓存永远命中不了，结果每次打开都要重下 ~39MB wasm + ~18MB pck。
# 服务 worker 在这条链路上被浏览器拒绝（脚本地址 302 时不允许注册），所以改成页面内方案：
# 构建时把两件的 md5 直接写进 index.html，运行时给 window.fetch 打补丁，
# 命中 IndexedDB 就直接返回字节，没命中才走网络并把结果存进去。哈希变了自然重新下。
WASM_HASH=$(md5sum pub/index.wasm | cut -d' ' -f1)
PCK_HASH=$(md5sum pub/index.pck | cut -d' ' -f1)
export WASM_HASH PCK_HASH
python3 - "$PWD/pub/index.html" <<'PYEOF'
import os, sys
path = sys.argv[1]
html = open(path).read()
if 'tps-asset-cache' in html:
    raise SystemExit(0)
snippet = """<script id="tps-asset-cache">
(function () {
\tvar H = { 'wasm': '__W__', 'pck': '__P__' };
\tvar REAL_FETCH = window.fetch ? window.fetch.bind(window) : null;
\tif (!REAL_FETCH || !window.indexedDB) { return; }
\tvar DB = 'tps-assets', STORE = 'files', dbPromise = null;
\tfunction db() {
\t\tif (dbPromise) { return dbPromise; }
\t\tdbPromise = new Promise(function (res, rej) {
\t\t\tvar r = indexedDB.open(DB, 1);
\t\t\tr.onupgradeneeded = function () { r.result.createObjectStore(STORE); };
\t\t\tr.onsuccess = function () { res(r.result); };
\t\t\tr.onerror = function () { rej(r.error); };
\t\t}).catch(function () { return null; });
\t\treturn dbPromise;
\t}
\tfunction read(key) {
\t\treturn db().then(function (d) {
\t\t\tif (!d) { return null; }
\t\t\treturn new Promise(function (res, rej) {
\t\t\t\tvar q = d.transaction(STORE, 'readonly').objectStore(STORE).get(key);
\t\t\t\tq.onsuccess = function () { res(q.result || null); };
\t\t\t\tq.onerror = function () { rej(q.error); };
\t\t\t});
\t\t});
\t}
\tfunction write(key, blob) {
\t\treturn db().then(function (d) {
\t\t\tif (!d) { return; }
\t\t\tvar t = d.transaction(STORE, 'readwrite');
\t\t\tt.objectStore(STORE).put(blob, key);
\t\t}).catch(function () {});
\t}
\tfunction trim(keep) {
\t\treturn db().then(function (d) {
\t\t\tif (!d) { return; }
\t\t\tvar t = d.transaction(STORE, 'readwrite');
\t\t\tvar q = t.objectStore(STORE).openCursor();
\t\t\tq.onsuccess = function () {
\t\t\t\tvar c = q.result;
\t\t\t\tif (!c) { return; }
\t\t\t\tif (!keep[c.key]) { c.delete(); }
\t\t\t\tc.continue();
\t\t\t};
\t\t}).catch(function () {});
\t}
\tvar KEEP = {};\n\tKEEP['wasm:' + H.wasm] = 1;\n\tKEEP['pck:' + H.pck] = 1;\n\ttrim(KEEP);
\tfunction kindOf(url) {
\t\tvar m = /(?:^|\\/)index\\.(wasm|pck)(?:$|[?#])/.exec(String(url));
\t\treturn m ? m[1] : null;
\t}
\twindow.fetch = function (input, init) {
\t\tvar url = (typeof input === 'string') ? input : (input && input.url) || '';
\t\tvar kind = kindOf(url);
\t\tif (!kind || !H[kind]) { return REAL_FETCH(input, init); }
\t\tvar key = kind + ':' + H[kind];
\t\treturn read(key).then(function (blob) {
\t\t\tif (blob) {
\t\t\t\treturn new Response(blob, { status: 200, headers: {
\t\t\t\t\t'Content-Type': kind === 'wasm' ? 'application/wasm' : 'application/octet-stream',
\t\t\t\t} });
\t\t\t}
\t\t\treturn REAL_FETCH(input, init).then(function (resp) {
\t\t\t\tif (resp && resp.ok) {
\t\t\t\t\ttry {
\t\t\t\t\t\tresp.clone().blob().then(function (b) { if (b.size > 1024) { write(key, b); } });
\t\t\t\t\t} catch (e) {}
\t\t\t\t}
\t\t\t\treturn resp;
\t\t\t});
\t\t}).catch(function () { return REAL_FETCH(input, init); });
\t};
})();
</script>
"""
snippet = snippet.replace('__W__', os.environ['WASM_HASH']).replace('__P__', os.environ['PCK_HASH'])
html = html.replace('</head>', snippet + '</head>', 1)
if 'tps-asset-cache' not in html:
    html = html.replace('</body>', snippet + '</body>', 1)
open(path, 'w').write(html)
print("断点缓存: 已注入 IndexedDB 资源缓存")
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
