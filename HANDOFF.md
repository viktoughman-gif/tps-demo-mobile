# TPS Demo Mobile · 交接说明

> 给下一个接手这个项目的 agent（或人）：读完这一页就能动手，不需要翻聊天记录。

## 30 秒上手

```bash
cd "$HOME/Documents/Godot/tps-demo"      # 本机仓库
bash sync.sh                             # 看云端有没有新提交（只读）
bash sync.sh -y                          # 真正拉下来（自动 stash 本地改动后快进）
open project.godot                       # 用 /Applications/Godot.app (4.7.stable) 打开工程
```

- 线上应用：`https://4mkpfe5zg07e9.doubao.link/app/app_17knj07egks`（app_id `app_17knj07ekgs`）
- 仓库：`https://github.com/viktoughman-gif/tps-demo-mobile`（`main` 是唯一分支）
- 远端 URL 里内嵌了 PAT（`git remote -v` 可见），**不要外传、不要贴到公开地方**；换 token 就 `git remote set-url`。
- 环境变量在 `~/.config/tps/handoff.env`，已由 `~/.zshrc` 自动 source：`TPS_REPO` / `TPS_GODOT_BIN` / `TPS_APP_ID` / `TPS_ONLINE_URL` / `TPS_SKILL_DIR`。

## 两台机器怎么分工

| 机器 | 路径 | 干什么 |
| --- | --- | --- |
| 云端 vm（Linux） | `~/tps-demo` | **构建 + 发布 + 跑无头自检**，这才是发布通道所在 |
| 本机 Mac | `~/Documents/Godot/tps-demo` | 编辑代码、开编辑器手动测、提交推送 |

代码只通过 GitHub 流转：云端发布完自动 `git push`，本机 `bash sync.sh -y` 就到位；本机改完 `git push`，云端 `git pull` 再发布。

**为什么发布必须在云端**：豆包发布凭证是按会话注入的，磁盘上没有、跨机器带不走（本机即使有 `lark-cli` 也大概率发不了）。本机也能打包（Web 导出模板要装），但真正上线走云端。

## 构建与发布（云端）

```bash
cd ~/tps-demo
bash /runtime/user_skills/godot-web-pack/scripts/pack_web.sh     # 导出 + 场景自检 + 体积
bash /runtime/user_skills/godot-web-pack/scripts/publish.sh app_17knj07ekgs
```

仓库里的同款脚本在 `skills/godot-web-pack/scripts/`，两边内容必须一致（改一个就同步另一个并提交）。

- `pack_web.sh` 会先无头加载 `menu/main_menu.tscn`、`roll/roll.tscn`、`sandbox/sandbox.tscn`、`player/player.tscn`，出现 `SCRIPT ERROR` 直接 `exit 1`——**导出不检查语法，跳过自检就会发出空白场景的包**（历史上真发生过，用户白测一轮）。
- `publish.sh` 轮询到 `status: finished` 才算成功，末尾自动 `git add` + commit + `git push`；push 失败要单独报告，不能当成功。

## 包体积 / 下载（重要，别踩回去）

平台把**每个子路径**都 302 到 `lf-miaoda-compiled-static.feishucdn.com/...?...X-Tos-Expires=600&X-Tos-Signature=...` 的临时地址，URL 每次变、响应还是 identity，所以：

- HTTP 缓存永远命中不了 → 曾出现每次冷开都重下 57MB（wasm 37.7M + pck 17.8M）。
- **service worker 在这条链路上不可用**：脚本地址会 302，Chrome 直接拒注册（`The script resource is behind a redirect, which is disallowed`）。

现在的做法（`pack_web.sh` 已内置，勿手改 `pub/`）：

1. 导出后额外产出 `index.wasm.gz`（38M→9.7M）和 `index.pck.gz`（17M→13M），首包 57MB → ~23MB；**原始文件必须保留**，给不支持 `DecompressionStream` 的旧浏览器回退。
2. md5 写进 `index.html` 的 `#tps-asset-cache` 脚本，注入点必须在 `</head>`（引擎启动脚本在 body，注入晚了 fetch 已经被调过）。
3. 运行时给 `window.fetch` 打补丁：先查 IndexedDB `tps-assets/files`（键 `kind:md5`），命中直出；未命中取 `.gz`、按魔数判断是否真压缩、解压后存进去再交给引擎。
4. **更新不会被缓存挡住**：键里带内容哈希，改了 `.gd` 重新导出 → pck 哈希变 → 只重下 pck。实测塞 1 字节进 pck，只有 `index.pck.gz` 被重新请求。

验收方式（别只看“能跑”）：本地起 `python3 -m http.server` + `chromium --headless=new --user-data-dir=<干净目录>` 连跑两次，统计服务端对 `index.wasm|index.pck` 的请求数，第一次 2（或 .gz），**第二次必须 0**。

## 已知坑

- 客户端缓存 `user://`，换版本要清站点数据；清站点数据会同时清掉 IndexedDB 资产缓存（退回全量下载）。
- `pub/` 是产物，已在 `.gitignore`，绝不入仓。
- 编辑器打开工程会改写一堆 `*.import`；同步前 `bash sync.sh -y` 会自动 stash，别硬 `git checkout .`。
- 本机 Web 导出模板缺失（`~/Library/Application Support/Godot/export_templates/4.7.stable/` 只有 android/ios/macos）——本机导出 Web 前要补 `web_release.zip`，否则只能云端打。

## 当前状态（写这份说明时）

- `main` = `ce726e3`（gzip 传输 + 哈希键缓存）
- 最近发布：`release 7717869238169521420`，线上 `finished`，首包 ~23MB，实测首开 8.1s、二次 4.2s 到引擎
- 位置：本机 `~/Documents/Godot/tps-demo-local-backup-20261211-1431/` 是从旧版本同步时挪出来的本地 `addons/ branding/ build/ tools/` 备份，确认没用到可以删。
