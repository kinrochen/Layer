// Only run Layer's bundled module. The clock and DOM stand in for one WebKit frame.
import { test } from "node:test";
import { strict as assert } from "node:assert";
import { readFileSync } from "node:fs";
import { setImmediate as settle } from "node:timers/promises";

const read = file => readFileSync(new URL("../../Plugins/Teleprompter.layerplugin/" + file, import.meta.url), "utf8");
const { defaults } = JSON.parse(read("manifest.json"));
const html = read("view.html");
const code = Buffer.from(read("main.js")).toString("base64");
let sequence = 0, now = 0;
const frames = new Set();
globalThis.requestAnimationFrame = callback => { frames.add(callback); return callback; };
globalThis.cancelAnimationFrame = callback => frames.delete(callback);
globalThis.ResizeObserver = class {
  constructor(callback) { this.callback = callback; }
  observe(stage) { this.stage = stage; stage.resize = this.callback; }
  disconnect() { delete this.stage.resize; }
};
function tick(ms) {
  for (let elapsed = 0; elapsed < ms; elapsed += 50) {
    now += 50;
    for (const callback of [...frames]) { frames.delete(callback); callback(now); }
  }
}

class Field extends EventTarget {
  constructor(id, tag) {
    super();
    Object.assign(this, { id, tagName: tag.toUpperCase(), value: "", textContent: "", style: {}, dataset: {} });
    this.ownerDocument = { createElement: () => ({}) };
  }
  replaceChildren(...children) { this.children = children; }
  // One short line per paragraph, plus half an em between paragraphs.
  get offsetHeight() { return (this.children.length * 2 - .5) * parseFloat(this.style.fontSize); }
  set children(list) {
    this.list = list;
    list.forEach((node, i) => Object.defineProperty(node, "offsetTop", { get: () => i * 2 * parseFloat(this.style.fontSize) }));
  }
  get children() { return this.list; }
  focus() {}
  emit(type, fields = {}) {
    const event = Object.assign(new Event(type, { cancelable: true }), fields);
    this.dispatchEvent(event);
    return event.defaultPrevented;
  }
  click() { if (!this.disabled) this.emit("click"); }
  input(value) { this.value = String(value); this.emit("input"); }
}

function fresh(script = "") {
  return { revision: 0, settings: { ...defaults.settings }, data: { ...defaults.data, script } };
}

async function open(snapshot = fresh()) {
  const tool = await import("data:text/javascript;base64," + code + "#" + ++sequence);
  const nodes = Object.fromEntries([...html.matchAll(/<(\w+)\s[^>]*?\bid="([^"]+)"/g)].map(([, tag, id]) => [id, new Field(id, tag)]));
  const controller = new AbortController();
  const ctx = {
    signal: controller.signal, snapshot, root: { querySelectorAll: () => Object.values(nodes) },
    async save({ baseRevision, settings, data }) {
      if (view.failure) throw view.failure;
      if (view.gate) await view.gate;
      if (baseRevision !== view.snapshot.revision) throw { code: "CONFLICT", current: view.snapshot };
      view.snapshot = { revision: baseRevision + 1, settings, data };
      return view.snapshot;
    }
  };
  const view = { ...nodes, tool, snapshot, close() { controller.abort(); tool.unmount(); } };
  tool.mount(ctx);
  return view;
}

test("新稿尊重输入法，过滤空段，保留原文，超过 32 KiB 时不能覆盖有效稿件", async () => {
  const v = await open();
  assert.equal(v.reader.hidden, true);
  assert.equal(v.read.disabled, true);
  assert.equal(v.prompter.emit("keydown", { key: " " }), false);
  v.script.emit("compositionstart");
  v.script.input("g");
  v.script.emit("change");
  assert.equal(v.snapshot.revision, 0);
  v.script.value = "第一段\n\n  <b>第二段</b> ";
  v.script.emit("compositionend");
  v.read.click();
  await settle();
  assert.equal(v.snapshot.data.script, v.script.value);
  assert.deepEqual(v.tape.children.map(c => c.textContent), ["第一段", "<b>第二段</b>"]);
  assert.equal(v.position.textContent, "第 1 / 2 段");
  v.edit.click();
  v.script.input("🌗".repeat(8300));
  v.script.emit("change");
  assert.equal(v.read.disabled, true);
  assert.match(v.status.textContent, /未保存/);
  assert.equal(v.snapshot.revision, 1);
  v.script.input("新稿");
  v.script.emit("change");
  await settle();
  assert.equal(v.snapshot.data.script, "新稿");
  v.close();
});

test("空格控制、播放中定期保存、改变字号速度和重开，保持段内进度且不自动播放", async () => {
  const v = await open();
  v.sample.click();
  await settle();
  assert.equal(v.prompter.emit("keydown", { key: " " }), true);
  v.prompter.emit("keydown", { key: " ", repeat: true });
  assert.equal(v.play.textContent, "暂停");
  tick(3500);
  await settle();
  assert.ok(v.snapshot.data.offset > 0);
  v.prompter.emit("keydown", { key: " " });
  await settle();
  const offset = v.snapshot.data.offset;
  assert.equal(frames.size, 0);
  v.font.input(40);
  v.font.emit("change");
  v.speed.input(15);
  v.speed.emit("change");
  await settle();
  v.stage.resize();
  assert.equal(v.snapshot.data.offset, offset);
  assert.deepEqual(v.snapshot.settings, { font: 40, speed: 15 });
  v.close();
  const restored = await open(v.snapshot);
  assert.equal(restored.play.textContent, "继续");
  assert.equal(restored.rate.textContent, "1.5×");
  assert.equal(restored.tape.style.transform, v.tape.style.transform);
  assert.equal(frames.size, 0);
  restored.stage.click();
  tick(1000);
  restored.close();
  assert.equal(frames.size, 0);
  assert.equal(restored.stage.resize, undefined);
});

test("按段跳转、滚轮微调、重读和回到开头，读到底自动停止并可重播", async () => {
  const v = await open(fresh("一\n二\n三"));
  v.next.click();
  v.play.click();
  tick(800);
  v.repeat.click();
  await settle();
  assert.equal(v.snapshot.data.paragraph, 1);
  assert.equal(v.snapshot.data.offset, 0);
  assert.equal(frames.size, 0);
  v.next.click();
  assert.equal(v.next.disabled, true);
  v.prev.click();
  assert.equal(v.position.textContent, "第 2 / 3 段");
  assert.equal(v.stage.emit("wheel", { deltaY: -8 }), true);
  assert.equal(v.position.textContent, "第 1 / 3 段");
  v.reset.click();
  assert.equal(v.play.textContent, "播放");
  v.stage.click();
  tick(16000);
  await settle();
  assert.equal(frames.size, 0);
  assert.equal(v.play.textContent, "重播");
  assert.equal(v.snapshot.data.offset, 10000);
  v.play.click();
  assert.equal(v.position.textContent, "第 1 / 3 段");
  v.close();
});

test("写入串行，失败可重试，其他位置有更新时停止并可手动找回未保存稿", async () => {
  const v = await open();
  let release;
  v.gate = new Promise(resolve => { release = resolve; });
  v.script.input("口播");
  v.script.emit("change");
  v.script.input("口播第二版");
  v.read.click();
  release();
  await settle();
  assert.equal(v.snapshot.revision, 2);
  assert.equal(v.snapshot.data.script, "口播第二版");
  v.failure = { code: "IO_ERROR" };
  v.edit.click();
  v.script.input("最后一版");
  v.script.emit("change");
  await settle();
  assert.equal(v.snapshot.revision, 2);
  assert.equal(v.retry.hidden, false);
  v.failure = null;
  v.retry.click();
  await settle();
  assert.equal(v.snapshot.data.script, "最后一版");
  v.script.input("还没保存的草稿");
  v.snapshot = { ...fresh("另一处修改"), revision: 4 };
  v.script.emit("change");
  await settle();
  assert.equal(v.script.value, "另一处修改");
  assert.equal(v.retry.textContent, "取回草稿");
  v.tool.update(fresh("旧通知"));
  v.retry.click();
  assert.equal(v.script.value, "还没保存的草稿");
  assert.equal(v.snapshot.data.script, "另一处修改");
  v.read.click();
  await settle();
  v.play.click();
  v.tool.update({ ...fresh("远程版本"), revision: 7 });
  assert.equal(frames.size, 0);
  assert.equal(v.script.value, "远程版本");
  v.close();
});
