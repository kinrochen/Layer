// Only import the trusted, bundled template. Never run a package supplied on the command line.
import { test } from "node:test";
import { strict as assert } from "node:assert";
import { readFileSync } from "node:fs";
import { setImmediate as settle } from "node:timers/promises";

const template = new URL("../templates/AspectRatio.layerplugin/", import.meta.url);
const read = file => readFileSync(new URL(file, template), "utf8");
const { defaults } = JSON.parse(read("manifest.json"));
const html = read("view.html");
const js = Buffer.from(read("main.js")).toString("base64");
let sequence = 0;

class Field extends EventTarget {
  constructor() {
    super();
    this.value = "";
    this.textContent = "";
    this.disabled = false;
  }
  async change(value) {
    assert.equal(this.disabled, false);
    this.value = value;
    this.dispatchEvent(new Event("change"));
    await settle();
  }
}

// Storage stub only. No real app, filesystem state, network, or browser access.
function fresh(settings = defaults.settings) {
  return { snapshot: structuredClone({ revision: 0, settings, data: defaults.data }), views: new Set() };
}

async function attach(instance) {
  // A distinct module cache key represents a new placement.
  const mod = await import("data:text/javascript;base64," + js + "#" + ++sequence);
  const nodes = Object.fromEntries([...html.matchAll(/\bid="([^"]+)"/g)].map(m => [m[1], new Field()]));
  const controller = new AbortController();
  const root = { querySelector: key => nodes[key.slice(1)] };
  const view = {
    ...nodes, mod, offline: false, paused: false,
    close() {
      instance.views.delete(view);
      controller.abort();
      mod.unmount();
    }
  };
  const save = async request => {
    if (controller.signal.aborted) throw { code: "CLOSED" };
    if (view.offline) throw { code: "IO_ERROR" };
    const { baseRevision, settings, data } = request;
    if (baseRevision !== instance.snapshot.revision) {
      throw { code: "CONFLICT", current: structuredClone(instance.snapshot) };
    }
    instance.snapshot = structuredClone({ revision: baseRevision + 1, settings, data });
    for (const other of instance.views) {
      if (other !== view && !other.paused) other.mod.update(structuredClone(instance.snapshot));
    }
    return structuredClone(instance.snapshot);
  };
  instance.views.add(view);
  mod.mount({ root, save, signal: controller.signal, snapshot: structuredClone(instance.snapshot) });
  return view;
}

test("新建、沿用设置和同步使用的三种结果", async () => {
  const source = fresh();
  const a = await attach(source);
  assert.equal(a.result.textContent, "1920 × 1080");
  await a.ratio.change("4:3");
  await a.width.change("1600");
  const independent = await attach(fresh());
  const copy = await attach(fresh(source.snapshot.settings));
  const linked = await attach(source);
  assert.equal(independent.result.textContent, "1920 × 1080");
  assert.equal(copy.result.textContent, "1920 × 1440");
  assert.equal(linked.result.textContent, "1600 × 1200");
  await linked.width.change("1280");
  assert.equal(a.result.textContent, "1280 × 960");
  await copy.ratio.change("1:1");
  assert.equal(copy.result.textContent, "1920 × 1920");
  assert.equal(a.ratio.value, "4:3");
  assert.equal(independent.ratio.value, "16:9");
  assert.equal(source.snapshot.revision, 3);
});

test("移除一个位置并重新挂载时读取最新结果，不回滚另一处的修改", async () => {
  const instance = fresh();
  const left = await attach(instance), right = await attach(instance);
  left.close();
  await left.width.change("424");
  assert.equal(instance.snapshot.revision, 0);
  await right.width.change("1280");
  const restored = await attach(instance);
  assert.equal(restored.result.textContent, "1280 × 720");
  restored.mod.update({ ...defaults, revision: 0 });
  assert.equal(restored.result.textContent, "1280 × 720");
  assert.equal(instance.snapshot.revision, 1);
});

test("落后的位置提交冲突时只读取新版本，禁止静默覆盖", async () => {
  const instance = fresh();
  const first = await attach(instance), stale = await attach(instance);
  stale.paused = true;
  await first.width.change("800");
  await stale.ratio.change("3:2");
  assert.equal(stale.result.textContent, "800 × 450");
  assert.equal(stale.ratio.value, "16:9");
  assert.match(stale.notice.textContent, /另一处已更新/);
  assert.equal(instance.snapshot.revision, 1);
});

test("输入预览不写盘，非法宽度不提交，保存失败保留重试", async () => {
  const instance = fresh();
  const a = await attach(instance);
  a.width.value = "1000";
  a.width.dispatchEvent(new Event("input"));
  assert.equal(a.result.textContent, "1000 × 563");
  assert.equal(instance.snapshot.revision, 0);
  for (const invalid of ["", "0", "1.5", "-3", "32769"]) {
    await a.width.change(invalid);
    assert.equal(a.result.textContent, "—");
    assert.equal(instance.snapshot.revision, 0);
  }
  a.offline = true;
  await a.width.change("960");
  assert.equal(a.retry.hidden, false);
  assert.equal(instance.snapshot.revision, 0);
  a.offline = false;
  a.retry.dispatchEvent(new Event("click"));
  await settle();
  assert.equal(a.retry.hidden, true);
  assert.equal(instance.snapshot.data.width, 960);
  assert.equal(instance.snapshot.revision, 1);
});
