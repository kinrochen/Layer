import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { setImmediate as settle } from "node:timers/promises";

// Only load the palette shipped with the repository. Each placement gets a new module.
const read = name => readFileSync(new URL("../../Plugins/Palette.layerplugin/" + name, import.meta.url), "utf8");
const html = read("view.html");
const js = Buffer.from(read("main.js")).toString("base64");
const { defaults } = JSON.parse(read("manifest.json"));
const initial = { ...defaults, revision: 0 };
let sequence = 0;

class Control extends EventTarget {
  value = "";
  disabled = false;
  dataset = {};
  children = [];
  style = { setProperty() {} };
  setAttribute(key, value) { this[key] = value; }
  replaceChildren() { this.children = []; }
  append(child) { this.children.push(child); }
  scrollIntoView() {}
  focus() { this.focused = true; }
  select() { this.selected = this.value; }
  input(value, event = "input") {
    this.value = value;
    this.dispatchEvent(new Event(event));
  }
  enter(composing = false) {
    this.dispatchEvent(Object.assign(new Event("keydown"), { key: "Enter", isComposing: composing }));
  }
  click(target = this) {
    this.dispatchEvent(Object.defineProperty(new Event("click"), "target", { value: target }));
  }
}

async function attach(snapshot = initial) {
  const mod = await import("data:text/javascript;base64," + js + "#" + ++sequence);
  const controller = new AbortController();
  const nodes = [...html.matchAll(/\bid="([^"]+)"/g)].map(([, id]) => Object.assign(new Control(), { id }));
  const root = {
    ownerDocument: { createElement: () => new Control() },
    querySelectorAll: () => nodes
  };
  const v = Object.fromEntries(nodes.map(node => [node.id, node]));
  const host = {
    snapshot: structuredClone(snapshot), writes: 0,
    group() { return this.snapshot.data.groups[this.snapshot.data.active]; },
    close() { controller.abort(); mod.unmount(); }
  };
  const save = async ({ settings, data, baseRevision }) => {
    host.writes++;
    if (host.error) throw host.error;
    if (host.pending) return host.pending;
    if (baseRevision !== host.snapshot.revision) throw { code: "CONFLICT", current: structuredClone(host.snapshot) };
    host.snapshot = structuredClone({ settings, data, revision: baseRevision + 1 });
    return structuredClone(host.snapshot);
  };
  mod.mount({ root, snapshot: structuredClone(snapshot), save, signal: controller.signal });
  return { v, mod, host };
}

test("空组、命名、重命名、切换、二次确认删除与重开", async () => {
  const { v, host } = await attach();
  assert.equal(host.writes, 0);
  v.create.click();
  v.draft.input("  夏季活动  ");
  v.draft.enter(true);
  assert.equal(host.writes, 0);
  v.draft.enter();
  await settle();
  assert.deepEqual(host.group(), { name: "夏季活动", colors: [] });
  assert.ok(v.edit.disabled);
  v.manage.click();
  v.draft.input(defaults.data.groups[0].name);
  v.apply.click();
  assert.match(v.notice.textContent, /同名/);
  v.draft.input("秋季活动");
  v.apply.click();
  await settle();
  assert.equal(host.group().name, "秋季活动");
  v.groups.input("0", "change");
  await settle();
  assert.deepEqual(host.group(), defaults.data.groups[0]);
  v.manage.click();
  v.remove.click();
  assert.equal(host.snapshot.data.groups.length, 2);
  v.cancel.click();
  v.manage.click();
  v.remove.click();
  v.remove.click();
  await settle();
  assert.equal(host.group().name, "秋季活动");
  v.manage.click();
  v.remove.click();
  v.remove.click();
  await settle();
  assert.equal(host.snapshot.data.groups.length, 0);
  host.close();
  const next = await attach(host.snapshot);
  assert.ok(next.v.add.disabled && !next.v.create.disabled);
  next.v.create.click();
  next.v.draft.input("新组");
  next.v.apply.click();
  await settle();
  assert.equal(next.host.group().name, "新组");
});

test("整批校验、换行粘贴、三位色值展开与去重，点击色块和整组选中 HEX 或 RGB", async () => {
  const { v, host } = await attach();
  const before = host.group().colors;
  v.hex.input("#fff #GHI");
  v.add.click();
  assert.equal(host.writes, 0);
  assert.match(v.notice.textContent, /HEX/);
  v.hex.input("#abc，abc\n #ABCDEF ；00ff00, " + before[0]);
  v.hex.enter();
  await settle();
  assert.deepEqual(host.group().colors, [...before, "#AABBCC", "#ABCDEF", "#00FF00"]);
  assert.equal(v.hex.value, "");
  v.hex.input("#aBc");
  v.add.click();
  assert.equal(host.writes, 1);
  v.swatches.click(v.swatches.children.at(-3));
  assert.equal(v.value.selected, "#AABBCC");
  assert.equal(v.value.focused, true);
  v.all.click();
  assert.equal(v.value.selected, host.group().colors.join(" "));
  assert.ok(v.swatches.children.every(button => button["aria-pressed"] === "true"));
  assert.equal(v.edit.hidden, true);
  assert.equal(host.writes, 1);
  v.format.input("rgb", "change");
  await settle();
  assert.match(v.value.value, /rgb\(170,187,204\) rgb\(171,205,239\) rgb\(0,255,0\)$/);
  assert.equal(v.hex.value, "#aBc");
  assert.equal(v.value.selected, v.value.value);
  v.all.click();
  assert.equal(v.swatches.children.filter(button => button["aria-pressed"] === "true").length, 1);
  assert.equal(v.edit.hidden, false);
  assert.equal(v.value.value, "rgb(170,187,204)");
  assert.equal(host.snapshot.settings.format, "rgb");
  host.close();
  const next = await attach(host.snapshot);
  next.v.all.click();
  assert.match(next.v.value.selected, /rgb\(171,205,239\) rgb\(0,255,0\)$/);
  const inherited = await attach({ ...initial, settings: host.snapshot.settings });
  assert.equal(inherited.v.format.value, "rgb");
  assert.deepEqual(inherited.host.group(), defaults.data.groups[0]);
});

test("调色预览可撤销，确认修改和移除才保存", async () => {
  const { v, host } = await attach();
  v.picker.input("#ab0123");
  assert.equal(v.hex.value, "#AB0123");
  v.add.click();
  await settle();
  v.edit.click();
  v.adjust.input("#334455", "change");
  assert.equal(v.swatches.children.at(-1).textContent, "334455");
  v.cancel.click();
  assert.equal(v.swatches.children.at(-1).textContent, "AB0123");
  assert.equal(host.writes, 1);
  v.edit.click();
  v.draft.input("012");
  v.apply.click();
  await settle();
  assert.equal(host.group().colors.at(-1), "#001122");
  v.edit.click();
  v.remove.click();
  v.remove.click();
  await settle();
  assert.deepEqual(host.group(), defaults.data.groups[0]);
});

test("容量和保存错误不改原组，允许用户修正输入或显式重试", async () => {
  const { host, v } = await attach();
  v.create.click();
  v.draft.input("字".repeat(12000));
  v.apply.click();
  assert.match(v.notice.textContent, /已满/);
  assert.equal(host.writes, 0);
  v.cancel.click();
  host.error = { code: "TOO_LARGE" };
  v.hex.input("abc");
  v.add.click();
  await settle();
  assert.equal(v.hex.value, "abc");
  assert.equal(v.retry.hidden, true);
  host.error = { code: "IO_ERROR" };
  v.add.click();
  await settle();
  assert.equal(v.retry.hidden, false);
  assert.deepEqual(host.snapshot, initial);
  host.error = null;
  v.retry.click();
  await settle();
  assert.equal(host.group().colors.at(-1), "#AABBCC");
  assert.equal(host.snapshot.revision, 1);
  assert.equal(v.retry.hidden, true);
});

test("冲突、过期的推送与异步回调均不能覆盖另一处的新色卡", async () => {
  const { host, v, mod } = await attach();
  const other = (revision, color) => ({
    revision, settings: defaults.settings, data: { active: 0, groups: [{ name: "同步", colors: [color] }] }
  });
  host.snapshot = other(1, "#FAFAFA");
  v.hex.input("#aaa");
  v.add.click();
  await settle();
  assert.match(v.notice.textContent, /另一处已更新/);
  assert.equal(v.value.value, "#FAFAFA");
  let release;
  host.pending = new Promise(resolve => { release = resolve; });
  v.hex.input("#abc");
  v.add.click();
  v.add.click();
  assert.equal(host.writes, 2);
  mod.update(other(3, "#123456"));
  mod.update(initial);
  release(other(2, "#000000"));
  await settle();
  assert.equal(v.value.value, "#123456");
  assert.equal(host.writes, 2);
  host.close();
  v.add.click();
  assert.equal(host.writes, 2);
});

test("浏览 16 组内置配色，取用单色及整组不写入收藏，返回时保留用户输入", async () => {
  const { v, host } = await attach();
  v.hex.input("#987");
  v.swatches.click(v.swatches.children[1]);
  v.inspire.click();
  assert.equal(v.palette.dataset.screen, "gallery");
  assert.equal(v.presets.children.length, 16);
  const names = new Set();
  for (const button of v.presets.children) {
    v.presets.click(button);
    assert.equal(v.palette.dataset.screen, "preview");
    assert.ok(v.hex.disabled && v.edit.hidden && v.add.disabled);
    assert.ok(!v.collect.disabled);
    assert.match(v.notice.textContent, /MetBrewer/);
    names.add(v.presetName.textContent);
    const colors = button.children[0].children.map(chip => chip.style.backgroundColor);
    assert.equal(colors.length, 5);
    assert.equal(new Set(colors).size, 5);
    assert.ok(colors.every(c => /^#[0-9A-F]{6}$/.test(c)));
    v.swatches.click(v.swatches.children[2]);
    assert.equal(v.value.selected, colors[2]);
    v.all.click();
    assert.equal(v.value.selected, colors.join(" "));
    v.back.click();
  }
  assert.equal(names.size, 16);
  v.back.click();
  assert.equal(v.palette.dataset.screen, "mine");
  assert.equal(v.hex.value, "#987");
  assert.equal(v.value.value, defaults.data.groups[0].colors[1]);
  assert.equal(host.writes, 0);
  assert.deepEqual(host.snapshot, initial);
});

test("灵感收藏为独立组，遇到重名保留原组，改名和重开后也不能重复收藏", async () => {
  const snapshot = structuredClone(initial);
  snapshot.data.groups[0].name = "睡莲池";
  const { v, host } = await attach(snapshot);
  v.inspire.click();
  v.presets.click(v.presets.children[0]);
  v.collect.click();
  v.collect.click();
  await settle();
  assert.equal(host.writes, 1);
  assert.deepEqual(host.group(), {
    name: "睡莲池 2",
    colors: ["#4E6D58", "#ABCCBE", "#E3CACF", "#9F6E71", "#41507B"]
  });
  assert.deepEqual(host.snapshot.data.groups[0], snapshot.data.groups[0]);
  v.manage.click();
  v.draft.input("项目配色");
  v.apply.click();
  await settle();
  host.close();
  const next = await attach(host.snapshot);
  next.v.inspire.click();
  assert.equal(next.v.presets.children[0].dataset.saved, "true");
  next.v.presets.click(next.v.presets.children[0]);
  assert.equal(next.v.collect.disabled, true);
  next.v.collect.click();
  assert.equal(next.host.writes, 0);
  next.v.back.click();
  next.v.back.click();
  next.v.edit.click();
  next.v.draft.input("fff");
  next.v.apply.click();
  await settle();
  next.v.inspire.click();
  next.v.presets.click(next.v.presets.children[0]);
  assert.equal(next.v.value.value, "#4E6D58");
  assert.equal(next.v.collect.disabled, false);
  assert.equal(next.host.group().colors[0], "#FFFFFF");
});

test("收藏内置配色失败能重试，保留手动输入，空收藏也可从灵感开始", async () => {
  const { v, host } = await attach();
  v.hex.input("#123456");
  v.inspire.click();
  v.presets.click(v.presets.children[0]);
  host.error = { code: "IO_ERROR" };
  v.collect.click();
  await settle();
  assert.equal(v.retry.hidden, false);
  assert.equal(v.palette.dataset.screen, "preview");
  assert.deepEqual(host.snapshot, initial);
  host.error = null;
  v.retry.click();
  await settle();
  assert.equal(v.hex.value, "#123456");
  assert.equal(host.snapshot.data.active, 0);
  assert.equal(host.snapshot.data.groups.length, 2);
  const empty = await attach({ ...initial, data: { active: 0, groups: [] } });
  empty.v.inspire.click();
  empty.v.presets.click(empty.v.presets.children[1]);
  empty.v.collect.click();
  await settle();
  assert.equal(empty.host.group().name, "富士湖光");
  assert.equal(empty.v.hex.disabled, false);
});
