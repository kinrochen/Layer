<p align="center">
  <a href="https://kinrochen.github.io/Layer/"><img src="docs/Layer.png" width="112" height="112" alt="Layer 应用图标"></a>
</p>

<h1 align="center">Layer</h1>

<p align="center">
  <strong>Mac 屏幕边缘的私人空间</strong><br>
  从不同应用收集截图、摘录、链接和文件，按项目保存布局和笔记。资料保存在本机，无需注册。
</p>

<p align="center">
  <a href="https://github.com/kinrochen/Layer/releases"><img alt="Layer Releases" src="https://img.shields.io/badge/Layer-Releases-416CDA?style=flat"></a>
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-24334A?logo=apple&amp;logoColor=white">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple-Silicon-48688B">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-native-F05138?logo=swift&amp;logoColor=white">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-24846E"></a>
</p>

<p align="center">
  <a href="https://kinrochen.github.io/Layer/"><strong>官方网站</strong></a>　·　
  <a href="docs/使用指南.md">使用指南</a>　·　
  <a href="#本地构建">本地构建</a>　·　
  <a href="PluginKit/README.md">插件开发</a>　·　
  <a href="https://github.com/kinrochen/Layer/issues">反馈问题</a>
</p>

[![Layer 空间里的潮汐影展项目，海报、摘录、链接和放映手册并排放在雾岭背景上。](docs/screenshots/board.webp)](https://kinrochen.github.io/Layer/)

## 试着把一个项目摊开

筹备影展时，场地链接在浏览器里，海报和放映手册存在访达里。把它们拖进同一个空间，旁边再贴一张便笺，提醒自己把今晚的场次放到首页。

1. **收进来**　指针停在屏边把手上 0.4 秒，拖入海报和放映手册，粘贴场地链接。也可以在空白画布打开「潮汐影展」示例。
2. **摊开看**　自由摆放卡片。选中手册按空格，查看 PDF 或搜索正文。把不同版本的海报叠在一起，留出比较的空间。
3. **带去用**　选中海报和场地链接，按 <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>C</kbd> 打开多选托盘，点按复制，或拖到正在编辑的文档里。
4. **留给明天**　存为工作夹，写一句续记。再打开时，摆放位置、缩放比例和下一步都还在。

| 工作夹 · 按项目整理 | 月份 · 沿时间回看 |
| :---: | :---: |
| [![工作夹封面与续记](docs/screenshots/folders.webp)](docs/screenshots/folders.webp) | [![按月份浏览资料和续记](docs/screenshots/months.webp)](docs/screenshots/months.webp) |

## 开始使用

适用于 **Apple 芯片 Mac**，需要 **macOS 14 或更高版本**，界面为简体中文。

[下载 Mac 版（DMG）](https://github.com/kinrochen/Layer/releases/latest/download/Layer-macOS.dmg)，双击打开 `Layer-macOS.dmg`，将 Layer 拖入「应用程序」。[官网](https://kinrochen.github.io/Layer/#get)会显示当前版本的公证状态，版本说明和校验文件见 [GitHub Releases](https://github.com/kinrochen/Layer/releases/latest)。

打开 Layer 后，在菜单栏找到两片交叠的图标。单击可唤起或收起空间，右键可打开设置。默认不占用程序坞。

| 快捷键 | 操作 | 快捷键 | 操作 |
| --- | --- | --- | --- |
| <kbd>⌥ ⇧ 空格</kbd> | 唤起或收起 Layer | <kbd>⌘ B</kbd> | 切换画布与紧凑托盘 |
| <kbd>⌘ V</kbd> / <kbd>⌘ O</kbd> | 粘贴或添加文件 | <kbd>⌘ F</kbd> | 搜索资料或预览正文 |
| <kbd>空格</kbd> | 打开或关闭预览 | <kbd>←</kbd> / <kbd>→</kbd> | 翻看预览 |
| <kbd>⌘ G</kbd> / <kbd>⇧ ⌘ G</kbd> | 叠放或拆开 | <kbd>⇧ ⌘ C</kbd> | 打开多选托盘 |
| <kbd>⌘ S</kbd> | 存为工作夹 | <kbd>⌘ R</kbd> | 写续记 |

更多操作见[使用指南](docs/使用指南.md)，包括[设置屏边把手](docs/使用指南.md#设置屏边把手)、[更换空间背景](docs/使用指南.md#更换空间背景)和[空格快速查看](docs/使用指南.md#空格快速查看)。

### 1.5.0 新增功能与改进

- **Markdown 便笺**　按 ⌘N 新建，在正文里按 ⌘B 加粗、⌘I 斜体、⌘K 插入链接、⌘E 插入行内代码。按 ⇧⌘P 切换编辑与预览，宽屏可选「分栏」边写边看。按 ⌘S 或 ⌘↵ 保存，返回会保留草稿。备注和来源在底栏展开。保存后按空格快速查看，⇧⌘T 切换阅读与原文。超过 192 KiB 的便笺显示完整原文。
- **只搜当前工作夹**　按 ⌘F，在搜索页顶部选择「当前工作夹」或「暂存区」。切换回「全部」会保留关键词和资料类型。预览正文中的 ⌘F 仍在文内查找。
- **图片文字检索**　在「设置 → 通用」开启后，Layer 会在本机从新到旧逐张识别资料库里的图片副本，新加入的图片也会自动识别。按 ⌘F 搜索图中文字，结果会随识别进度更新。可在图片菜单里优先识别选中的图片。关闭后停止识别和检索，已有索引可在设置中清除，不随备份导出。
- **预览时勾选**　在多选托盘或「整理暂存区」打开预览，用 ← → 翻页，按 M 或点预览右下角勾选、取消勾选。返回原页后再批量复制、拖出或移动。翻页本身不会改变勾选。
- **从续记取用**　打开续记的关联资料，确认要带走的卡片，点「放入托盘」。移到其他工作夹或已归档的资料需要手动勾选。已删除、原件离线的资料不会带出。点「完成」回到续记。
- **对外导出**　选择「导出所选…」后核对标题、正文、网址、文件名和图片。对外副本默认省略工作夹名、备注和来源，引用文件只列名称。图片保留原有元数据。需要完整笔记时选「改为个人留存…」。
- **PDF 摘录**　在 PDF 预览中点「摘录」，选中同一页内的文字，再点「摘录」保存。从摘录预览点「回到 PDF 第 X 页」查看高亮原文。原件缺失或内容改变时，摘录文字仍保留。
- **剪贴板历史**　在「设置 → 边缘与快捷键」开启后，按 ⌥⇧V 打开独立小窗。单击记录正文或缩略图即可粘贴到原应用。也可用 ↑ ↓ 或按住 ⌥⇧ 连按 V 选择和预览，按回车粘贴。到末尾会回到第一条，自定义快捷键也支持连按。搜索后只在匹配结果中循环。点「仅复制」或按 ⌘1 至 ⌘9 只恢复到剪贴板。按 ⌘↵ 直接放入暂存区，保留当前剪贴板内容。
  跨应用粘贴需要允许 Layer 发送 ⌘V。可在小窗点「打开系统设置」，也可从「设置 → 边缘与快捷键 → 跨应用粘贴」查看授权状态。未授权时所选内容已复制，关闭小窗后可手动按 ⌘V。
  - macOS 27.3 及以上，在「隐私与安全 → 系统与 App 保护覆盖」主列表点「＋」添加当前的 Layer.app。若进入了「无项目」详情，点「完成」回到主列表，移除原来的受限条目后再添加。仅在信任此版本且接受整机控制权限时，选择「覆盖系统保护」并按系统提示确认。此授权范围远超粘贴，详见 [Apple 的权限说明](https://support.apple.com/en-us/149699)。
  - 从 Layer 打开系统设置后，两分钟内会自动复检。已检测到系统授权但仍不能发送 ⌘V 时，可点「重启 Layer」。重启会保留历史并再次检测。如果没有提示，也可以在权限说明下点「重启 Layer 后复检」。权限生效后，返回原应用重新打开历史即可使用，无需逐一添加。Layer 只向打开小窗时的前台应用发送一次 ⌘V。切换应用或剪贴板内容改变时，Layer 会取消本次操作。授权后不会自动重放上一次粘贴。
  选中图片可查看预览。复制单张可读取的本地图片时，历史会在内存限额内保留图片数据，临时文件被清理后仍可暂存。普通文件和多文件记录仍依赖原件。
  点图钉或按 ⌘P 置顶、取消置顶。新记录排在置顶项下方。置顶项计入 50 条上限，退出、重启、锁屏或关闭历史都会保留。关闭后仍可从菜单栏打开小窗，点垃圾桶清空全部历史（含置顶项）。

## 空间插件

<img align="right" width="38%" alt="夜班列车沿日本海岸线行驶时的专注计时器" src="docs/screenshots/v142-ride.webp">

### 夜班列车

从镰仓到江之岛，给自己一段不被打扰的时间。选一条线路，写下这趟车上想完成的事。到站时，给下次的自己留一句话，收进车票夹。

在画布上选择「＋ → 插件 → 安装夜班列车」。插件可以放进多个工作夹，各自保存进度或共用一份数据。

[查看五条线路](docs/夜班列车.md) · [阅读插件源码](Plugins/NightTrain.layerplugin/)

<br clear="both">

### 提词器（1.5.0 起）

在「＋ → 插件」选择「安装提词器…」。粘贴口播稿，每行一段，点「进入提词」。点正文或在提词区按空格播放、暂停。点标题栏的「置顶」可让提词器在别的应用上方继续滚动。可以边读边调整字号和速度，说错一句时点「重读本段」。关闭悬浮窗会暂停并保存进度。

[提词器插件包](Plugins/Teleprompter.layerplugin/) · [使用现有版本手动安装](PluginKit/README.md)

### 色卡配色收藏（1.5.0 起）

在「＋ → 插件」选择「安装色卡配色收藏…」。点「灵感」预览 16 组来自 [MetBrewer](https://github.com/BlakeRMills/MetBrewer) 的配色，点「收藏整组」保留自己的副本。也可以新建配色组，一次粘贴多个 HEX 色值，再点「收藏」。点色块或「整组」后按 ⌘C 复制。可在 HEX 和 RGB 之间切换。

[色卡插件包](Plugins/Palette.layerplugin/) · [配色组操作](PluginKit/README.md#色卡配色收藏)

在自己的配色组中点标题栏的「吸色」，工作台会暂时隐藏。点选屏幕上的颜色后回到色卡，可再吸几种颜色一起收藏。按 Esc 可取消。置顶和屏幕吸色需要更新 Layer，仅安装插件包无法给旧版工作台添加这两个按钮。

### 做一个自己的插件

在「设置 → 插件」中复制开发规范，或从[示例模板](PluginKit/templates/AspectRatio.layerplugin/)开始。用 HTML、CSS 和 JavaScript 编写界面，将整个 `.layerplugin` 文件夹导入 Layer。请只安装来源可信的插件。

[开发说明](Resources/LayerPluginGuide.md) · [插件规范](PluginKit/SPEC.md) · [模板与校验工具](PluginKit/README.md)

## 存储与隐私

- **本机保存**　无需注册。剪贴板历史、图片识字与相关资料功能默认关闭。开启后，剪贴板历史在本机加密保存，密钥存入登录钥匙串，最多保留 50 条、合计 32 MiB（含缩略图预算）。历史不随资料库备份导出。锁屏或关闭功能时暂停记录，恢复后不补录。
- **原件保留**　移除卡片不会删除访达里的原件。普通文件默认只保留引用，备份时请另存原文件。
- **升级前备份**　从 1.3.x 升级时，建议先在「设置 → 存储与备份」中备份。首次写入插件数据后，旧版无法再打开升级后的资料库。

## 本地构建

使用带有 macOS 26 或更新 SDK 的 Xcode。应用使用 Swift、AppKit 和 SwiftUI，数据保存在 SQLite 中，无需安装第三方 Swift 依赖。

```sh
git clone https://github.com/kinrochen/Layer.git
cd Layer
Scripts/package.sh release
open "dist/$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)/Layer.app"
```

脚本读取 [Info.plist](Resources/Info.plist) 中的版本号，生成 Layer.app、DMG 安装包、应用和插件各自的 ZIP 及校验文件。默认使用本机临时签名。面向其他 Mac 分发前，请使用 Developer ID 签名并完成 Apple 公证。

开发时也可以打开 [Layer.xcodeproj](Layer.xcodeproj)，选择 **Layer** 和 **My Mac**，按 <kbd>⌘ R</kbd> 运行。Debug 使用独立的开发资料库。

<details>
<summary><strong>代码导览与定向测试</strong></summary>

| 路径 | 职责 |
| --- | --- |
| [Sources/LayerCore](Sources/LayerCore/) | 数据库、布局、搜索、备份与恢复 |
| [Sources/Layer](Sources/Layer/) | 菜单栏、画布、预览、托盘与拖放 |
| [PluginKit](PluginKit/) · [Plugins](Plugins/) | 插件规范、校验工具和随附插件 |
| [Tests](Tests/) · [Scripts](Scripts/) | 核心测试、界面验证与打包脚本 |
| [website](website/) | [静态官网及发布说明](docs/官网.md) |

按改动范围选择检查。例如，修改插件时可运行以下命令。

```sh
Scripts/swift test --filter PluginTests
node --test PluginKit/tests/night-train.test.mjs
node --test PluginKit/tests/teleprompter.test.mjs
node --test PluginKit/tests/palette.test.mjs
python3 -B PluginKit/layer_plugin.py check Plugins/NightTrain.layerplugin
python3 -B PluginKit/layer_plugin.py check Plugins/Teleprompter.layerplugin
python3 -B PluginKit/layer_plugin.py check Plugins/Palette.layerplugin
```

</details>

## 参与项目

请按[贡献指南](CONTRIBUTING.md)记录每次功能改动。多个提交可以一起发布。维护者确认版本和提交后，按[发布流程](docs/发布流程.md)在 GitHub 审批构建、打标签和发布。

欢迎提交 [Issue](https://github.com/kinrochen/Layer/issues) 或 Pull Request。反馈问题时，请附上 macOS 与 Layer 版本、复现步骤、预期和实际结果。提交界面改动时，附上使用示例资料的截图会更方便复查。

Layer 按 [MIT 许可证](LICENSE) 发布。官网图标与图片来源见[素材说明](docs/官网.md#素材来源)。
