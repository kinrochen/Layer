# 给你的 Mac 添张边桌

24 秒。开场在访达选中一张海报和一份 PDF，把它们拖到屏边，停在把手上打开暂存区。空格核对场次，再用「＋ → 插件 → 夜班列车」给写邀请函留 25 分钟。选中资料按 ⇧⌘C，按住「附件」标题把两个文件拖进邮件。点「完成」回桌面时，列车还在走。

## 在 Mac 上重做短片

在仓库根目录执行 `Scripts/promo/render.sh`。需要 Xcode 或命令行工具、Python 3（NumPy、SciPy）、带 libx264 的 FFmpeg、Node.js、playwright-core 和本机 Chrome。playwright-core 可装在项目根目录或 `.work/site-check`，设置 `CHROME_PATH` 可指定 Chrome 的可执行文件。中间文件放在 `.work/promo/`。修改分镜或配乐后执行 `Scripts/promo/render.sh --reuse-assets` 可复用已生成的桌面图标和插件帧。

- `dist/Promo/Layer-Web.mp4` 和 `Layer-Vertical.mp4` 分别为 1920 × 1080 和 1080 × 1920，60 fps，各有一张同名 JPG 封面。
- 两份 `-720p.mp4` 为 30 fps 网页版本。更新本地官网时，分别复制为 `website/assets/layer.mp4` 和 `website/assets/layer-vertical.mp4`。渲染脚本本身不会改动官网。

## 分镜和素材

- `Film.swift` 控制镜头、屏边投放与预览。`Desktop.swift` 和 `Handoff.swift` 分别绘制桌面、访达及邮件草稿。横竖版独立排版。取材于 Layer 自带的海面和雾岭壁纸、图标以及 `docs/screenshots/` 中的示例截屏。菜单栏、程序坞、示例文件、窗口和鼠标操作是为演示绘制的场景。系统图标由 `assets/icons.swift` 从本机系统组件读取，不访问真实桌面或邮件。
- `Workspace.swift` 绘制工作台和卡片。`Identity.swift`、`Folders.swift` 绘制品牌画面和封面。`score.py` 合成配乐、按键声和列车音效。
- `NightTrain.swift` 合成插件窗口，演示假定此插件已经安装。`train.cjs` 在本机无头浏览器加载仓库里的夜班列车，用固定的示例时间和内存数据驱动插件本身。发车后每秒采样 30 帧，插件不可见时按同一时间线跳过对应帧。
- `python3 Scripts/promo/web-train.py` 由同一插件生成官网试乘页 `website/assets/night-train.html`。更新插件时重新生成。试乘页在沙盒 iframe 内运行，关闭即丢弃演示进度。

## 只看关键帧

首次生成图标和插件帧后，时间参数以秒为单位，以下命令会把单帧 JPG 写入 `.work/promo/`。

```sh
xcrun swiftc -whole-module-optimization -module-cache-path "$PWD/.work/module-cache" Scripts/promo/*.swift -o .work/promo/render
.work/promo/render wide 0.75 2.32 4.42 6.28 8.92 10.87 12.9 16.52 19.5 cover
.work/promo/render portrait 8.92 11.25 17.35 cover
```
