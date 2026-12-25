# 请按以下规范开发一个可以直接导入 Layer 的插件

请根据我附在文末的需求，交付适用于 Mac 应用 Layer 的离线插件。若我没有写需求，先问我希望插件做什么。不要直接交付下面的示例。功能超出 v1 能力时，先说明具体限制，提出可行的本地方案。

## 我要收到的文件

请直接创建一个以 .layerplugin 结尾的文件夹，例如 MyTool.layerplugin。支持交付附件时，把整个文件夹压缩成 ZIP，解压后第一层就是 MyTool.layerplugin。不能创建附件时，按文件名逐个给出完整代码和保存方法。不要省略代码。

文件夹里只能有以下四个非空普通文件。名称区分大小写，UTF-8 编码，无 BOM 和 NUL。不要放子目录、链接、说明、依赖、测试或额外入口。

- manifest.json　不超过 64 KiB
- view.html　不超过 128 KiB
- style.css　不超过 128 KiB
- main.js　不超过 512 KiB

下文包含完整约束和一个可运行例子，不需要访问 Layer 源码。请把实际需求做完整，使用自己的插件编号和名称，附简短的使用说明与可验证的操作步骤。说明和测试放在包外。

## 清单 v1

严格使用下面示例的 8 个顶层字段，全部必填，不加字段。每个对象不允许重复键。所有数字必须有限。只写标准 JSON，不写注释。

- id 至少三段，用英文句点分隔，总长最多 100。每段以小写英文字母开头，只含小写字母、数字和段内不连续的短横线。匹配 ^[a-z][a-z0-9]*(?:-[a-z0-9]+)*(?:\.[a-z][a-z0-9]*(?:-[a-z0-9]+)*){2,}$ 。避免与其他插件重名。更新时保持不变。
- name 为 1 到 40 个字符，不能有首尾空白或控制字符。
- version 使用三段十进制整数，每段 0 至 999999，无前导零。同一编号的代码改变时必须递增版本号。
- apiVersion 和 stateVersion 固定为整数 1。升级要兼容已经保存的数据。
- size 仅含 width、height、minWidth、minHeight。逻辑点整数，宽 160 至 720，高 40 至 2000，初始尺寸不可小于最小尺寸。这里的高度只算内容区，Layer 另加标题栏。
- permissions 必须是空数组 []。
- defaults 仅含 settings 和 data，各为 JSON 对象。settings 放可复用的偏好，data 放实例内容。新建时均从默认值开始。沿用设置只复制 settings，同步使用共享同一实例的两部分数据，布局各自独立。

## 界面与权限

view.html 只放一个 XML 兼容的闭合 HTML 片段，根为 div、section 或 article。所有属性值用引号。布尔属性也要写值，例如 hidden="hidden"。使用 &amp; 表示文本中的 &。input、br、hr 自闭合。button 必须明确 type="button"。不用整页结构、DOCTYPE、注释、脚本、内联样式、事件属性或处理指令。

只可使用这些标签
div section article header footer aside p span strong b em small h1 h2 h3 ol ul li pre code table thead tbody tr td th button label input output select option textarea progress meter canvas br hr

只可使用这些属性
class id role lang dir hidden for type value min max step required readonly disabled checked selected placeholder minlength maxlength rows inputmode autocomplete width height colspan rowspan scope

另外允许小写 aria-* 和 data-*，后缀须以字母开头，后接小写字母、数字或短横线。id 唯一并匹配 ^[A-Za-z][A-Za-z0-9_-]*$ 。for 指向同一片段内的 id。input type 仅可为 text number search checkbox radio range color date time。

只在 ctx.root 内查找和操作界面，用户输入用 textContent 或控件 value 显示。响应式布局，适配最小尺寸、明暗外观、增强对比度、减少透明度和减少动态效果。支持键盘、可见焦点和中文输入法组合输入。仅绘制内容，外框、菜单、移动、缩放、标题栏由宿主负责。优先使用 --layer-text、--layer-secondary、--layer-control、--layer-stroke、--layer-accent 并提供系统颜色回退。不要用外部资源、字体下载、CSS @import、url() 或 image-set()。

插件在隔离的前台 WebKit 视图中运行。禁止网络、外部导航、任意文件和系统访问、命令执行、剪贴板接口、浏览器持久化、读取其他资料或插件、原生消息、后台任务、动态执行或加载代码。不要依赖框架、Node.js、外部服务或在线模型。切换空间、缩为图标或关闭后视图可随时销毁。计时类状态应保存时间戳，重新显示时计算进度。

## JavaScript 接口与存储

main.js 是一个自包含 ES 模块。只导出 mount、update、unmount 三个命名函数，推荐直接使用示例的 export function 写法。无默认导出、外部引入、顶层副作用或顶层异步初始化。不要在注释和字符串中仿写导出声明。

- mount(ctx) 每次挂载调用一次。用 ctx.snapshot 绘制，不可在初始渲染时写回状态。ctx.root 是内容区 HTMLElement。ctx.signal 是 AbortSignal，用于注销监听与检查异步操作是否失效。
- ctx.snapshot 是只读快照 {revision, settings, data}，revision 从 0 开始。不要直接修改快照。
- await ctx.save({baseRevision, settings, data}) 提交两份完整对象。baseRevision 必须等于当前 revision。Promise 成功返回修订号加一的新快照。失败时拒绝并带 code。串行提交，成功后再确认保存。不要逐帧写盘。
- update(snapshot) 收到其他同步位置的新快照。仅应用更高 revision，不再触发写回。异步结果不能覆盖更新的版本。
- unmount() 清除计时器、动画、观察器和引用。signal 已取消，禁止发起保存。重要修改应在用户确认、控件变化或编辑结束时及时提交，不依赖退出回调。

{settings, data} 紧凑 JSON 的 UTF-8 合计不超过 32768 字节，最外层深度为 0，最深 12 层。数值绝对值不超过 9007199254740991。不可包含 __proto__、constructor、prototype 键、非法 Unicode、非有限值或非 JSON 值。限制历史条数和输入长度。不保存令牌、密码或文件副本。

错误处理
- CONFLICT 附带 current。显示新状态，并让用户决定是否重新修改，不自动覆盖。
- INVALID、TOO_LARGE 保留最后有效状态，提示修正输入或减小数据。
- IO_ERROR 提示未保存，保留修改供显式重试。
- CLOSED 停止交互和重试。异步返回若 signal 已取消，立即结束。

## 四个文件的最小示例

请借鉴文件格式和接口，按我的需求重写内容。

### manifest.json

```json
{
  "id": "example.local.tap-counter",
  "name": "计数器",
  "version": "1.0.0",
  "apiVersion": 1,
  "stateVersion": 1,
  "size": { "width": 260, "height": 140, "minWidth": 210, "minHeight": 128 },
  "permissions": [],
  "defaults": { "settings": {}, "data": { "n": 0 } }
}
```

### view.html

```html
<section aria-label="计数器">
  <output id="value" aria-live="polite"></output>
  <button id="plus" type="button">加一</button>
  <span id="state" role="status"></span>
</section>
```

### style.css

```css
section { display:grid; justify-items:center; gap:6px; padding:10px; color:var(--layer-text, CanvasText); }
output { font:600 24px system-ui; }
button { background:var(--layer-control, ButtonFace); color:inherit; padding:5px 16px; border:1px solid var(--layer-stroke, ButtonBorder); border-radius:12px; }
button:focus-visible { outline:2px solid var(--layer-accent, Highlight); }
span { font-size:12px; }
```

### main.js

```js
let view;
function paint(v) {
  v.value.textContent = String(v.snap.data.n);
}
export function mount(ctx) {
  const find = id => ctx.root.querySelector("#" + id);
  const v = view = { ctx, snap: ctx.snapshot, value: find("value"), plus: find("plus"), state: find("state") };
  paint(v);
  v.plus.addEventListener("click", async () => {
    if (v.plus.disabled || ctx.signal.aborted) return;
    const base = v.snap;
    v.plus.disabled = true;
    v.state.textContent = "正在保存…";
    try {
      const saved = await ctx.save({
        baseRevision: base.revision, settings: base.settings, data: { n: base.data.n + 1 }
      });
      if (ctx.signal.aborted || view !== v || saved.revision <= v.snap.revision) return;
      v.snap = saved;
      paint(v);
      v.plus.textContent = "加一";
      v.state.textContent = "已保存";
    } catch (error) {
      if (ctx.signal.aborted || view !== v) return;
      if (error.code === "CLOSED") { view = null; return; }
      if (error.code === "CONFLICT") update(error.current);
      else if (base.revision === v.snap.revision) {
        v.plus.textContent = "重试加一";
        v.state.textContent = error.code === "IO_ERROR" ? "未保存，请重试" : "数据超限，请检查";
      }
    } finally {
      if (view === v && !ctx.signal.aborted) v.plus.disabled = false;
    }
  }, { signal: ctx.signal });
}
export function update(snapshot) {
  if (!view || view.ctx.signal.aborted || snapshot.revision <= view.snap.revision) return;
  view.snap = snapshot;
  paint(view);
  view.plus.textContent = "加一";
  view.state.textContent = "另一处已更新，请确认";
}
export function unmount() { view = null; }
```

## 交付前检查

检查包内四个文件、清单字段、标签属性、模块语法和三个导出、状态容量。验证新建、同步、保存后重开、提交冲突、最小尺寸和清理行为。若你能访问 Layer 项目，可用 python3 PluginKit/layer_plugin.py check MyTool.layerplugin --json 校验，替换为实际目录名。没有工具时逐项自检，如实列出未验证项。不要声称已在 Layer 中测试过，除非确实测试了。

告诉我解压后在 Layer 打开「设置 → 插件 → 安装本地插件…」，选择整个 .layerplugin 文件夹，核实来源和版本后确认安装，再点「添加到当前空间」。不要让我将 ZIP 或代码片段直接拖入工作台。

## 我的插件需求

（在这里写下插件应该做什么、操作方式、希望保存的数据和外观。）
