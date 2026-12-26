# 给你的 Mac 添张边桌

20 秒短片跟着「潮汐影展」走一遍。指针唤出边桌，四样东西陆续放好。翻开放映手册确认时间，再把海报和手册拖进给朋友的邮件。切回影展时，桌上的东西还在原位。

## 离线渲染

在装有 Xcode、FFmpeg（含 libx264）和 Python 3（NumPy、SciPy）的 Mac 上，从仓库根目录运行 `Scripts/promo/render.sh`。输出保存在 `dist/Promo/`，中间文件放在 `.work/promo/`。不依赖运行中的 Layer，也不读取个人资料库。

- `Layer-Web.mp4` 和 `Layer-Vertical.mp4` 分别为 1920 × 1080 和 1080 × 1920，60 fps。各有一张同名 JPG 封面。
- 两份 `-720p.mp4` 为 30 fps 网页版本。更新本地官网时，分别复制为 `website/assets/layer.mp4` 和 `website/assets/layer-vertical.mp4`。渲染脚本本身不会改动官网。

## 改一镜

时间单位是秒。`Film.swift` 控制镜头和节奏，`Workspace.swift` 绘制卡片，`Handoff.swift` 演示跨应用拖拽，`Folders.swift` 和 `Identity.swift` 分别绘制工作夹和品牌画面。竖屏独立排版。修改后可以先编译，再只看指定帧。

```sh
xcrun swiftc -whole-module-optimization -module-cache-path "$PWD/.work/module-cache" Scripts/promo/*.swift -o .work/promo/render
.work/promo/render portrait 4.4 11.9 cover
```

成片使用 Layer 自带的海面插画、雾岭壁纸、图标和 `docs/screenshots/` 里的示例截屏。画面由 Core Graphics 和 Core Text 逐帧合成，卡片、邮件草稿和操作轨迹是为演示绘制的场景。配乐、按键和滑动声由 `score.py` 合成，无旁白。
