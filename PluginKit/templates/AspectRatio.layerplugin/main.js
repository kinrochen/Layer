// 每个摆放位置单独加载模块。持久状态只通过宿主传递。
let current = null;

const ratios = new Map([
  ["16:9", [16, 9]], ["9:16", [9, 16]], ["4:3", [4, 3]], ["3:2", [3, 2]], ["1:1", [1, 1]]
]);

function preview(view) {
  const width = Number(view.width.value);
  const parts = ratios.get(view.ratio.value);
  if (!parts || !Number.isInteger(width) || width < 1 || width > 32768) {
    view.result.textContent = "—";
    view.notice.textContent = "宽度需为 1 至 32768 的整数";
    return false;
  }
  const height = Math.max(1, Math.round(width * parts[1] / parts[0]));
  view.result.textContent = width + " × " + height;
  return true;
}

function show(view, message = "高度四舍五入到整像素") {
  view.width.value = String(view.latest.data.width);
  view.ratio.value = view.latest.settings.ratio;
  view.retry.hidden = true;
  view.notice.textContent = message;
  preview(view);
}

async function commit(view) {
  if (view !== current || view.busy || view.ctx.signal.aborted || !preview(view)) return;
  const base = view.latest;
  const width = Number(view.width.value);
  const ratio = view.ratio.value;
  if (width === base.data.width && ratio === base.settings.ratio) {
    show(view);
    return;
  }
  view.busy = true;
  view.retry.hidden = true;
  view.width.disabled = view.ratio.disabled = true;
  view.notice.textContent = "正在保存…";
  try {
    const saved = await view.ctx.save({
      baseRevision: base.revision,
      settings: { ...base.settings, ratio },
      data: { ...base.data, width }
    });
    if (current !== view || view.ctx.signal.aborted) return;
    if (saved.revision > view.latest.revision) view.latest = saved;
    show(view, view.latest.revision === saved.revision ? "已保存" : "已同步较新的结果");
  } catch (error) {
    if (current !== view || view.ctx.signal.aborted) return;
    if (error.code === "CONFLICT" && error.current.revision > view.latest.revision) {
      view.latest = error.current;
    }
    if (view.latest.revision > base.revision) {
      show(view, "另一处已更新，请重新修改");
    } else {
      view.notice.textContent = "未保存";
      view.retry.hidden = false;
    }
  } finally {
    if (current === view && !view.ctx.signal.aborted) {
      view.busy = false;
      view.width.disabled = view.ratio.disabled = false;
    }
  }
}

/** @param {LayerV1.Context} ctx */
export function mount(ctx) {
  const get = id => ctx.root.querySelector("#" + id);
  const view = {
    ctx, latest: ctx.snapshot, busy: false,
    width: get("width"), ratio: get("ratio"), result: get("result"),
    notice: get("notice"), retry: get("retry")
  };
  current = view;
  const options = { signal: ctx.signal };
  view.width.addEventListener("input", () => {
    view.retry.hidden = true;
    view.notice.textContent = "按回车或离开输入框保存";
    preview(view);
  }, options);
  view.width.addEventListener("keydown", event => {
    if (event.key === "Enter" && !event.isComposing) {
      event.preventDefault();
      void commit(view);
    }
  }, options);
  view.width.addEventListener("change", () => commit(view), options);
  view.ratio.addEventListener("change", () => commit(view), options);
  view.retry.addEventListener("click", () => commit(view), options);
  show(view);
}

/** @param {LayerV1.Snapshot} snapshot */
export function update(snapshot) {
  const view = current;
  if (!view || view.ctx.signal.aborted || snapshot.revision <= view.latest.revision) return;
  view.latest = snapshot;
  if (!view.busy) show(view, "已同步另一处的修改");
}

export function unmount() {
  current = null;
}
