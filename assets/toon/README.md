# 三渲二实验资源

## 模型来源与许可

- 模型：**Alicia Solid**（ニコニ立体ちゃん），作者 DWANGO Co., Ltd.
- 下载地址：https://raw.githubusercontent.com/vrm-c/UniVRM/master/Tests/Models/Alicia_vrm-0.51/AliciaSolid_vrm-0.51.vrm
- 原始站点：https://3d.nicovideo.jp/alicia/
- 许可：可免费用于影像作品、自制游戏、技术演示；**表記不要**、可改编、可商用（法人除外）。详见官方特设页。

## 为什么在 `exclude_filter` 里

这个 glb 带 8 张贴图，导入后让 `index.pck` 从 17.0MB 涨到 23.0MB，deploy zip 会顶到 55.9MB（超过 50MiB 上限）。
所以 `export_presets.cfg` 里追加了 `assets/toon/*, toon/*`：**只在编辑器/本地跑，不进线上主包**。
要真的在线上用，得走远端 `level.pck` / `store.pck` 那套按需下载，不能塞主包。

## 用法

- 编辑器里直接开 `toon/toon_showcase.tscn`，会自动缓慢自转。
- 命令行出图（Linux 无 GPU 时用 xvfb + 软件渲染）：

```
xvfb-run -a -s "-screen 0 1280x1600x24" ~/tools/Godot_v4.7-stable_linux.x86_64 \
  --path . --rendering-driver opengl3 --resolution 900x1200 \
  toon/toon_showcase.tscn -- --shot=/tmp/toon.png --angle=35
```

## 实现要点

- `toon.gdshader` 是 `unshaded` + 手写「假光」二值化：不走 Godot 的 `light()`，避免 `LIGHT_COLOR` 里的 π 与能量叠加导致过曝（这个坑在 Godot 里很容易踩，实测会把肤色/白裙直接吹成纯白）。
- 明暗用 `smoothstep(shadow_step±shadow_soft, dot(N,L))` 切两档，阴影染色偏冷（`shadow_tint`）。
- 描边是 `next_pass` + `cull_front` + 顶点沿法线外扩（`outline.gdshader`），按部件给不同宽度：头发/丝带 0.0016、脸/眼 0.0012、身体 0.0035。

## 注意（跨机器）

`export_presets.cfg` 在本仓库的 `.gitignore` 里（按机器本地保存），所以那行 `assets/toon/*, toon/*` 的剔除**不会随 git 传过去**：换机器或换 agent 时，要么手工加，要么先 `git status --ignored` 确认。
忘了加的直接后果就是 zip 顶到 55.9MB，deploy 被 50MiB 上限拒掉。


## 皮肤接入（ALICIA 走按需下载，不进主包）

Alicia 现在是 `player/character_skins.gd` 的 `REMOTE` 里的一项（id `alicia`），行为等同皮肤：

- 选择器里出现 ALICIA 芯片，第一次点会从 GitHub 三个镜像下 7.6MB glb 到 `user://skins/alicia.glb`，之后秒切；
- 挂载时 `yaw=180` 把 VRM 的 +Z 朝向掰到控制器前方，`height=1.72`、`toon=true`（三渲二 + 描边）；
- 动作用 `player/remote_rig.gd` 的重定向驱动（她不带任何 clip），骨骼角色靠名字猜（Hips/LeftArm/LeftUpLeg 这套 Mixamo 命名），20 对关节；
- shader 放在 `assets/shaders/`（主包内，几十 KB），模型本体仍被 `assets/toon/*` 剔除，主包体积不变。

自检/出图：`xvfb-run ... --rendering-driver opengl3 res://test/skin_remote_shot.tscn`（会往 `screenshots/toon/` 出 10~13 号图）。
