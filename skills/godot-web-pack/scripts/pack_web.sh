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

# --- 资源自缓存 + gzip 传输：绕开平台的临时签名地址，并把首包压到 1/2.5 -----------
# 平台给每个静态文件返回 302 + 带 t= 和 X-Tos-Expires=600 的临时地址，URL 每次都变，
# 浏览器 HTTP 缓存永远命中不了；而且响应是 identity，57MB 原样传输。
# service worker 在这条链路上被拒（脚本地址 302 时不允许注册），所以改成页面内方案：
#   1) 导出后额外产出 index.wasm.gz / index.pck.gz（38M→9.7M、17M→13M），首包 ~23MB；
#   2) 构建时把两件 md5 写进 index.html，运行时给 window.fetch 打补丁：
#      先查 IndexedDB，命中直出；否则取 .gz、就地解压，存入 IndexedDB 后再交给引擎。
#   3) 旧浏览器没有 DecompressionStream 时回退原始 index.wasm / index.pck（两件都发）。
# md5 要在 Linux(md5sum) 和 macOS(md5) 上都能算
md5of() { if command -v md5sum >/dev/null 2>&1; then md5sum "$1" | cut -d' ' -f1; else md5 -q "$1"; fi; }
WASM_HASH=$(md5of pub/index.wasm)
PCK_HASH=$(md5of pub/index.pck)
gzip -9 -n -c pub/index.wasm > pub/index.wasm.gz
gzip -9 -n -c pub/index.pck > pub/index.pck.gz
export WASM_HASH PCK_HASH
python3 - "$PWD/pub/index.html" <<'PYEOF'
import os, sys
path = sys.argv[1]
html = open(path).read()
if 'tps-asset-cache' in html:
    raise SystemExit(0)
snippet = """<script id="tps-asset-cache">
(function () {
	var H = { 'wasm': '__W__', 'pck': '__P__' };
	var REAL = window.fetch ? window.fetch.bind(window) : null;
	if (!REAL || !window.indexedDB) { return; }
	var DB = 'tps-assets', STORE = 'files', dbPromise = null;
	function db() {
		if (dbPromise) { return dbPromise; }
		dbPromise = new Promise(function (res, rej) {
			var r = indexedDB.open(DB, 1);
			r.onupgradeneeded = function () { r.result.createObjectStore(STORE); };
			r.onsuccess = function () { res(r.result); };
			r.onerror = function () { rej(r.error); };
		}).catch(function () { return null; });
		return dbPromise;
	}
	function read(key) {
		return db().then(function (d) {
			if (!d) { return null; }
			return new Promise(function (res, rej) {
				var q = d.transaction(STORE, 'readonly').objectStore(STORE).get(key);
				q.onsuccess = function () { res(q.result || null); };
				q.onerror = function () { rej(q.error); };
			});
		});
	}
	function write(key, blob) {
		return db().then(function (d) {
			if (!d) { return; }
			var t = d.transaction(STORE, 'readwrite');
			t.objectStore(STORE).put(blob, key);
		}).catch(function () {});
	}
	function trim(keep) {
		return db().then(function (d) {
			if (!d) { return; }
			var t = d.transaction(STORE, 'readwrite');
			var q = t.objectStore(STORE).openCursor();
			q.onsuccess = function () {
				var c = q.result;
				if (!c) { return; }
				if (!keep[c.key]) { c.delete(); }
				c.continue();
			};
		}).catch(function () {});
	}
	var KEEP = {};
	KEEP['wasm:' + H.wasm] = 1;
	KEEP['pck:' + H.pck] = 1;
	trim(KEEP);
	function kindOf(url) {
		var m = /(?:^|\/)index\.(wasm|pck)(?:$|[?#])/.exec(String(url));
		return m ? m[1] : null;
	}
	function ctype(k) { return k === 'wasm' ? 'application/wasm' : 'application/octet-stream'; }
	// 平台若把 .gz 直接带着 content-encoding 下发，浏览器已经解好了，按魔数判断更稳。
	function unpack(buf) {
		var u = new Uint8Array(buf);
		if (!(u[0] === 0x1f && u[1] === 0x8b)) { return Promise.resolve(buf); }
		if (typeof DecompressionStream === 'undefined') {
			return Promise.reject(new Error('no DecompressionStream'));
		}
		return new Response(new Blob([buf]).stream().pipeThrough(new DecompressionStream('gzip')))
			.arrayBuffer();
	}
	window.fetch = function (input, init) {
		var url = (typeof input === 'string') ? input : (input && input.url) || '';
		var kind = kindOf(url);
		if (!kind || !H[kind]) { return REAL(input, init); }
		var key = kind + ':' + H[kind];
		return read(key).then(function (blob) {
			if (blob) {
				return new Response(blob, { status: 200, headers: { 'Content-Type': ctype(kind) } });
			}
			return REAL(String(url) + '.gz', { cache: 'no-store' }).then(function (r) {
				if (!r.ok) { throw new Error('gz ' + r.status); }
				return r.arrayBuffer();
			}).then(unpack).then(function (bytes) {
				var b = new Blob([bytes], { type: ctype(kind) });
				if (b.size > 1024) { write(key, b); }
				return new Response(b, { status: 200, headers: {
					'Content-Type': ctype(kind), 'Content-Length': String(b.size) } });
			});
		}).catch(function () { return REAL(input, init); });
	};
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
