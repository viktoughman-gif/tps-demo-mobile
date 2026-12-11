---
name: godot-web-pack
display_name: "Godot网页打包"
description: "为 Godot 项目（默认 tps-demo-mobile / TPS 移动端 demo）导出 Web 包并发布到豆包应用。核心规则：主包只装代码、场景定义和 UI，关卡几何/纹理/glb、商店与皮肤等大件一律剔除，改由运行时从云端 .pck 下载挂载。当任务是导出 Web、压缩 pck 体积、发布或更新豆包线上链接、撞上 50MiB 上传上限、或线上黑屏怀疑资源缺失时使用。"
---

# Godot网页打包

给 Godot Web 导出定死的打包规则：**主包小而快，大资源走云端 pck**。不要为了"跑得起来"把整包塞进主包，也不要一超限就去换发布渠道（用户明确不要 GitHub Pages，嫌下载慢）。

## 一、先读项目里的加载代码，不要凭猜

任何剔除动作之前先确认远端加载确实存在：

```bash
grep -rn "\.pck\"" --include=*.gd ~/tps-demo | grep -v addons
```

TPS demo 的现状（改动前复核，以代码为准）：

- `level_host.gd` → 下 `tps-level-host/main/level.pck` 到 `user://level.pck`，`load_resource_pack` 挂载。关卡几何、纹理、`level/*.glb` 都在里面。
- `assets/store_host.gd` → 下 `tps-demo-mobile/main/store.pck` 到 `user://store.pck`。商店、皮肤这类内容在里面。
- 三档 URL 备选：`gh-proxy.com` 前缀 → `raw.githubusercontent.com` → `github.com/.../raw`。

只要能 grep 到"下载 + 挂载"，`level/` 下的大件就可以放心剔除；`level/*.tscn`、`levels/*` 等场景定义仍留在主包，跑到该场景时依赖会从已挂载的 pck 解析。

## 二、导出配置（唯一正确形态）

`export_presets.cfg` 的 Web 预设必须满足：

```ini
variant/thread_support=false
exclude_filter="test/*, shots/*, build/*, screenshots/*, store.pck, *.blend, level/geometry/*, level/textures/*, level/*.glb"
```

- `thread_support=false`：不要求 COOP/COEP 响应头，任何静态托管都能跑。
- `vram_texture_compression` 对 desktop/mobile 保持 true。
- 剔除清单就是体积的全部答案：`structure.glb`、`core.glb`、`player.glb` 及导入产物占大头；只调 `process/size_limit` 对 pck 体积无效（实测 2048 前后 pck 字节数不变）。

## 三、打包与发布

```bash
bash <skill>/scripts/pack_web.sh              # 导出 + 报体积
bash <skill>/scripts/publish.sh app_xxx       # 发到已有豆包应用；不给参数则新建
```

**发布前必须验场景（硬门禁，不许跳过）：** `pack_web.sh` 会先用无头模式逐个加载 `menu/main_menu.tscn`、`roll/roll.tscn`、`sandbox/sandbox.tscn`、`player/player.tscn`，出现 `SCRIPT ERROR` 就 `exit 1` 停在打包之前。

原因：**导出不检查脚本语法**。`.gd` 里删掉一个函数、写错一个符号，导出照样成功、zip 照样打出、deploy 照样 `finished`，装到手机上就是那个场景全空白——用户会以为是自己的操作问题，白测一轮。所以任何改动过 `.gd` 的版本，都先跑这条自检；要手工复验某个场景就直接：

```bash
timeout 60 <godot> --headless --path . --quit-after 30 roll/roll.tscn 2>&1 | grep -A1 "SCRIPT ERROR"
```

**改 `.gd` 的纪律：** 不要用"从 A 函数切到 B 函数"的整块替换（会把中间的函数一起删掉，而且语法仍然合法、不报错）。逐个函数替换，替换后确认相邻函数（如 `_make_button`）还在，再跑上述自检。

体积硬上限（超了就是 400/413，不是权限问题）：

| 通道 | 上限 | 交付形态 |
| --- | --- | --- |
| `apps +deploy --dir` | 50 MiB zip | `doubao.link/app/<app_id>` 默认走这条 |
| `apps +html-publish` | 20 MiB | 单文件站，Godot 包放不进 |

参考基线：剔除法下 `index.pck` ≈ 16.9M、`index.wasm` ≈ 37.7M、zip ≈ 23.7MB；不剔除时 pck ≈ 56M、zip ≈ 54.5MiB（超限被拒）。

发布后必须轮询到 `status: finished`，用 `apps +release-get` 返回的 `online_url` 交付，不要自己拼链接。

**发布后必须推 GitHub（用户明确要求，不可跳过）：** `publish.sh` 末尾会自动执行 `sync_github`——把工作区里改动过的源码提交（提交信息带本次 `release_id`），再 `git push origin HEAD`。语义是"线上包与仓库永远一致"：用户按线上链接测的版本，必须能在仓库里找到对应提交。

- `pub/` 是导出产物，已在 `.gitignore` 里排除，任何情况下都不进仓库。
- push 失败（凭证/网络）不能当成成功：脚本会打印失败原因，此时源码已在本地提交，需要重试推送后再告诉用户"已同步"。
- 手动补推：`git -C ~/tps-demo push origin HEAD`。
- 仓库地址 `https://github.com/viktoughman-gif/tps-demo-mobile`（仅作代码备份，不作为分发渠道——用户否决用 GitHub Pages 发布，嫌下载慢）。

## 四、验收

1. `index.html`、`index.pck`、`index.wasm` 均 200，wasm 的 `content-type` 为 `application/wasm`，pck 支持 Range。
2. 手机打开链接，等首屏 pck 拉完，能进关卡而不是黑屏或报 `Could not load res://level/...`。
3. 黑屏优先怀疑剔除过头：把 `level/geometry/*` 或对应 `.glb` 加回主包再发一版，体积仍有富余。

## 五、坑

- 客户端会缓存到 `user://`，换版本测试前清站点数据，否则测的是旧 pck。
- 云主机没有 WebGL2，不能拿它当"能跑"的证据；真机或带 GPU 的浏览器才算数。
- 豆包发布凭证由平台按会话注入，磁盘上不存在、跨机器不可携带：换机器后旧应用只能读不能发，只能在同一台机器上发或新建应用。这是身份限制，不是打包问题。
- `export_presets.cfg` 要在两台机器都提交，否则两边导出的包不一致。

## 六、重复下载 / 每次重下几十 MB

现象：手机每次冷开都要重下 ~39MB `index.wasm` + ~17MB `index.pck`。

原因：豆包静态托管把**每一个子路径**都 302 到 `lf-miaoda-compiled-static.feishucdn.com/...?...X-Tos-Expires=600&X-Tos-Signature=...`，URL 每次带新签名，浏览器 HTTP 缓存永远不命中。注意 **service worker 在这种链路上不可用**：Chrome 明确拒绝注册"脚本地址会 302"的 SW（报 `The script resource is behind a redirect, which is disallowed`），所以 SW 方案在这家托管上是死路。

现方案（`pack_web.sh` 已内置，勿手工改 `pub/`）：

- 构建时额外产出 `index.wasm.gz` / `index.pck.gz`（38M→9.7M、17M→13M，首包从 ~57MB 降到 ~23MB），原始文件保留，供不支持 `DecompressionStream` 的旧浏览器回退。
- 两件的 md5 写进 `index.html` 的 `#tps-asset-cache` 脚本（无需运行时再取 json，避开跨域读 302 响应）。
- 该脚本**必须注入在 `</head>`**——引擎启动脚本在 body 里，注入晚了 `fetch` 已经被调用过。
- 运行时给 `window.fetch` 打补丁：请求名以 `index.wasm`/`index.pck` 结尾时（Godot 传的是相对名，正则要允许无前导 `/`），先查 IndexedDB `tps-assets/files`，键为 `kind:md5`；命中直接 `new Response(blob, …)` 返回；未命中才去取同名 `.gz`（按魔数 `1f 8b` 判断是否真压缩，CDN 若已解压则直接使用），解压后存进 IndexedDB 再交给引擎。
- **更新不会被打缓存挡住**：键里带内容哈希，改了 `.gd` 重新导出 → pck 哈希变 → 只重下 pck（wasm 复用）。实测把 1 个字节塞进 pck 后，只有 `index.pck.gz` 被重新请求。
- 启动时用 openCursor 删掉不匹配当前哈希的旧条目，避免每版都留 57MB。

验证方法（本地即可，别只看"能跑"）：`python3` 起本地服务 + `chromium --headless=new --user-data-dir=<干净目录>` 连续跑两次，统计服务端对 `index.wasm|index.pck` 的请求数——第一次 2，**第二次必须 0**；同时看 profile 下 `Default/IndexedDB` 是否涨到 ~55M。

注意事项：清站点数据/隐私模式会丢缓存（退回全量下载）；Safari 对非安装站点的存储有配额，写失败时 `write()` 静默跳过、只退化不报错。
