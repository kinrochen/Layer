let current = null;

function hex(text) {
  const match = /^#?([0-9a-f]{3}|[0-9a-f]{6})$/i.exec(text.trim());
  if (!match) return null;
  const digits = match[1].toUpperCase();
  return "#" + (digits.length === 3 ? digits.replace(/./g, "$&$&") : digits);
}

function parseColors(text) {
  const colors = text.split(/[\s,，;；、]+/).filter(Boolean).map(hex);
  return colors.length && !colors.includes(null) ? [...new Set(colors)] : [];
}

function channels(color) {
  return [1, 3, 5].map(i => parseInt(color.slice(i, i + 2), 16));
}

// Choose the higher contrast foreground for the check and swatch label.
function ink(color) {
  const [r, g, b] = channels(color).map(x => x / 255)
    .map(c => c <= .04045 ? c / 12.92 : ((c + .055) / 1.055) ** 2.4);
  return .2126 * r + .7152 * g + .0722 * b > .179 ? "#000" : "#fff";
}

const live = v => current === v && !v.ctx.signal.aborted && !v.closed;
const active = v => v.snapshot.data.groups[v.snapshot.data.active];

function message(v, text, error = false, retry = null) {
  v.el.notice.textContent = text;
  v.el.notice.dataset.error = String(error);
  v.retry = retry;
  v.el.retry.hidden = !retry;
}

function controls(v) {
  const e = v.el, group = active(v);
  const locked = v.busy || v.closed, reading = locked || !!v.mode;
  e.palette.setAttribute("aria-busy", String(v.busy));
  e.groups.disabled = e.manage.disabled = reading || !group;
  e.create.disabled = reading;
  e.add.disabled = e.picker.disabled = e.hex.disabled = reading || !group;
  e.edit.disabled = e.all.disabled = e.value.disabled = e.format.disabled = reading || !group?.colors.length;
  for (const item of e.swatches.children) item.disabled = reading;
  for (const field of [e.draft, e.adjust, e.remove, e.apply, e.cancel]) field.disabled = locked;
}

function selection(v, focus = false) {
  const e = v.el, colors = active(v)?.colors ?? [];
  const values = v.all ? colors : colors.slice(v.index, v.index + 1);
  e.all.setAttribute("aria-pressed", String(v.all));
  e.edit.hidden = v.all;
  e.value.dataset.group = String(v.all);
  for (const item of e.swatches.children) {
    item.setAttribute("aria-pressed", String(v.all || Number(item.dataset.index) === v.index));
  }
  e.value.value = values.map(c => e.format.value === "rgb" ? "rgb(" + channels(c).join(",") + ")" : c).join(" ");
  if (focus) {
    e.value.focus();
    e.value.select();
    e.value.scrollTop = 0;
    message(v, v.all ? "已选中整组色值，按 ⌘C 复制" : "已选中色值，按 ⌘C 复制");
  }
}

function paint(button, color) {
  button.style.backgroundColor = color;
  button.style.color = ink(color);
  button.textContent = color.slice(1);
}

function show(v, text) {
  const e = v.el, { groups, active: index } = v.snapshot.data;
  const group = groups[index], colors = group?.colors ?? [];
  v.index = Math.max(0, Math.min(v.index, colors.length - 1));
  v.mode = null;
  v.all = false;
  e.editor.hidden = true;
  e.tools.hidden = false;
  e.groups.replaceChildren();
  const doc = v.ctx.root.ownerDocument;
  for (const [i, item] of groups.entries()) {
    const option = doc.createElement("option");
    option.value = String(i);
    option.textContent = item.name + " · " + item.colors.length + " 色";
    e.groups.append(option);
  }
  e.groups.value = String(index);
  e.format.value = v.snapshot.settings.format;
  e.swatches.replaceChildren();
  e.swatches.dataset.hint = group ? "选择颜色或粘贴 HEX，收藏第一张色卡" : "点击「新建」创建一组配色";
  const columns = colors.length ? Math.ceil(colors.length / Math.ceil(colors.length / 5)) : 1;
  e.swatches.style.setProperty("--columns", columns);
  for (const [i, color] of colors.entries()) {
    const button = doc.createElement("button");
    button.type = "button";
    button.className = "swatch";
    button.dataset.index = String(i);
    button.setAttribute("aria-label", "选取 " + color);
    paint(button, color);
    e.swatches.append(button);
  }
  e.swatches.children[v.index]?.scrollIntoView({ block: "nearest" });
  selection(v);
  controls(v);
  message(v, text ?? (colors.length ? "点色块或「整组」，按 ⌘C 复制" : "支持 3 位或 6 位 HEX，多个用空格分隔"));
}

// Keep inputs intact on failure. A retry belongs only to the current revision.
async function save(v, data, index, text, settings = v.snapshot.settings) {
  if (!live(v) || v.busy) return;
  const base = v.snapshot;
  if (new TextEncoder().encode(JSON.stringify({ settings, data })).length > 32768) {
    message(v, "收藏已满，请减少色值或移除不用的配色", true);
    return;
  }
  v.busy = true;
  let reselect = false;
  controls(v);
  message(v, "正在保存…");
  try {
    const snapshot = await v.ctx.save({ baseRevision: base.revision, data, settings });
    if (!live(v) || v.snapshot !== base) return;
    v.snapshot = snapshot;
    v.index = index;
    if (data === base.data) {
      // Changing only the output format keeps the current swatches and pending input.
      reselect = true;
      return;
    }
    const switched = data.active !== base.data.active || data.groups.length !== base.data.groups.length;
    if (switched || !v.mode) v.el.hex.value = "";
    show(v, text);
  } catch (error) {
    if (!live(v) || v.snapshot !== base) return;
    if (error?.code === "CONFLICT" && error.current) {
      update(error.current);
    } else if (error?.code === "CLOSED") {
      v.closed = true;
      message(v, "会话已关闭，修改未保存", true);
    } else if (["INVALID", "TOO_LARGE"].includes(error?.code)) {
      message(v, "未保存，请检查名称或减少色值", true);
    } else {
      message(v, "修改未保存，请在离开前重试", true, () => save(v, data, index, text, settings));
    }
  } finally {
    if (current === v && !v.ctx.signal.aborted) {
      v.busy = false;
      v.el.groups.value = String(v.snapshot.data.active);
      v.el.format.value = v.snapshot.settings.format;
      controls(v);
      selection(v, reselect);
    }
  }
}

function changeGroup(v, patch, index, text) {
  const data = v.snapshot.data;
  const groups = data.groups.slice();
  groups[data.active] = { ...active(v), ...patch };
  return save(v, { ...data, groups }, index, text);
}

function add(v) {
  const colors = active(v).colors;
  const input = parseColors(v.el.hex.value);
  if (!input.length) return message(v, "请输入 3 位或 6 位 HEX，多个用空格分隔", true);
  const additions = input.filter(c => !colors.includes(c));
  if (!additions.length) return message(v, "这些颜色已在本组中");
  const next = colors.concat(additions);
  changeGroup(v, { colors: next }, next.length - 1, "已收藏 " + additions.length + " 色");
}

function begin(v, mode) {
  const e = v.el, group = active(v);
  v.mode = mode;
  v.confirming = false;
  e.tools.hidden = true;
  e.editor.hidden = false;
  e.caption.textContent = { create: "新建配色组", group: "编辑配色组名称", color: "编辑色值" }[mode];
  e.adjust.hidden = mode !== "color";
  e.remove.hidden = mode === "create";
  e.remove.textContent = mode === "color" ? "移除颜色" : "删除整组";
  e.draft.placeholder = mode === "color" ? "#AABBCC" : "配色组名称";
  e.draft.value = mode === "create" ? "" : mode === "color" ? group.colors[v.index] : group.name;
  if (mode === "color") e.adjust.value = e.draft.value;
  controls(v);
  message(v, mode === "color" ? "可直接选色或输入 HEX" : "输入名称，按回车保存");
  e.draft.focus();
  e.draft.select();
}

function apply(v) {
  const value = v.el.draft.value.trim();
  const { groups, active: index } = v.snapshot.data;
  if (v.mode === "color") {
    const color = hex(value), colors = active(v).colors.slice();
    if (!color) return message(v, "请输入 3 位或 6 位 HEX", true);
    if (color === colors[v.index]) return show(v);
    if (colors.includes(color)) return message(v, "这个颜色已在本组中", true);
    colors[v.index] = color;
    return changeGroup(v, { colors }, v.index, "色值已更新");
  }
  if (!value) return message(v, "请输入配色组名称", true);
  if (v.mode === "group" && active(v).name === value) return show(v);
  if (groups.some((g, i) => (v.mode === "create" || i !== index) && g.name === value)) {
    return message(v, "已有同名配色组，请换个名称", true);
  }
  if (v.mode === "create") {
    return save(v, { active: groups.length, groups: [...groups, { name: value, colors: [] }] }, 0, "已新建配色组");
  }
  return changeGroup(v, { name: value }, v.index, "配色组已改名");
}

function remove(v) {
  if (!v.confirming) {
    v.confirming = true;
    v.el.remove.textContent = "确认删除";
    message(v, v.mode === "color" ? "移除当前颜色？" : "删除本组和全部色卡？", true);
    return;
  }
  if (v.mode === "color") {
    const colors = active(v).colors.filter((_, i) => i !== v.index);
    return changeGroup(v, { colors }, v.index, "已移除颜色");
  }
  const data = v.snapshot.data, groups = data.groups.filter((_, i) => i !== data.active);
  return save(v, { groups, active: Math.max(0, Math.min(data.active, groups.length - 1)) }, 0, "已删除配色组");
}

export function mount(ctx) {
  const el = Object.fromEntries([...ctx.root.querySelectorAll("[id]")].map(node => [node.id, node]));
  const v = current = { ctx, el, snapshot: ctx.snapshot, index: 0, busy: false, closed: false };
  const on = (node, event, handler) => node.addEventListener(event, ev => {
    if (live(v) && !v.busy && !node.disabled) handler(ev);
  }, { signal: ctx.signal });
  const enter = (node, action) => on(node, "keydown", ev => {
    if (ev.key === "Enter" && !ev.isComposing) {
      ev.preventDefault();
      action(v);
    }
  });
  on(el.groups, "change", () => save(v, { ...v.snapshot.data, active: Number(el.groups.value) }, 0));
  on(el.format, "change", () => save(v, v.snapshot.data, v.index, undefined, { format: el.format.value }));
  on(el.swatches, "click", ev => {
    if (v.mode || ev.target.dataset.index == null) return;
    v.index = Number(ev.target.dataset.index);
    v.all = false;
    selection(v, true);
  });
  on(el.all, "click", () => { v.all = !v.all; selection(v, true); });
  on(el.value, "click", () => selection(v, true));
  on(el.create, "click", () => begin(v, "create"));
  on(el.manage, "click", () => begin(v, "group"));
  on(el.edit, "click", () => begin(v, "color"));
  on(el.cancel, "click", () => show(v));
  on(el.remove, "click", () => remove(v));
  on(el.apply, "click", () => apply(v));
  on(el.add, "click", () => add(v));
  on(el.retry, "click", () => v.retry?.());
  enter(el.hex, add);
  enter(el.draft, apply);
  for (const [picker, field] of [[el.picker, el.hex], [el.adjust, el.draft]]) {
    const preview = () => {
      const color = hex(field.value);
      if (color) picker.value = color;
      if (v.mode === "color") paint(el.swatches.children[v.index], color || active(v).colors[v.index]);
      v.confirming = false;
      el.remove.textContent = v.mode === "color" ? "移除颜色" : "删除整组";
      message(v, v.mode ? "修改尚未保存" : "多个 HEX 用空格或逗号分隔");
    };
    const pick = () => { field.value = picker.value.toUpperCase(); preview(); };
    on(picker, "input", pick);
    on(picker, "change", pick);
    on(field, "input", ev => { if (!ev.isComposing) preview(); });
  }
  show(v);
}

export function update(snapshot) {
  const v = current;
  if (!v || !live(v) || snapshot.revision <= v.snapshot.revision) return;
  const editing = v.busy || v.mode || v.retry || v.el.hex.value;
  v.snapshot = snapshot;
  v.index = 0;
  v.el.hex.value = "";
  show(v, editing ? "另一处已更新，本次修改未保存" : "已同步另一处的配色");
}

export function unmount() {
  current = null;
}
