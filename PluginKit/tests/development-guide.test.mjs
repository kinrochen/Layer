import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, mkdtempSync, mkdirSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { execFileSync } from "node:child_process";

const guide = readFileSync(new URL("../../Resources/LayerPluginGuide.md", import.meta.url), "utf8");
const parts = [...guide.matchAll(/^### ([\w.]+)\n\n```\w+\n([\s\S]+?)\n```/gm)];

test("复制开发规范中的四段示例可以直接组装成 v1 插件", () => {
  const tmp = mkdtempSync(join(tmpdir(), "layer-guide-"));
  try {
    const dir = join(tmp, "Example.layerplugin");
    mkdirSync(dir);
    const names = ["manifest.json", "view.html", "style.css", "main.js"];
    assert.deepEqual(parts.map(match => match[1]), names);
    for (const [, name, source] of parts) writeFileSync(join(dir, name), source);
    const checker = fileURLToPath(new URL("../layer_plugin.py", import.meta.url));
    const result = execFileSync("python3", ["-B", checker, "check", dir, "--json"], {encoding:"utf8"});
    assert.equal(JSON.parse(result).ok, true);
    assert.doesNotMatch(guide, /\/Volumes\/|\/Users\/|file:\/\//);
  } finally {
    rmSync(tmp, {recursive:true, force:true});
  }
});

test("示例正确处理保存、冲突、重试和卸载", async () => {
  const code = parts.find(([, file]) => file === "main.js")[2];
  const example = await import("data:text/javascript;base64," + Buffer.from(code).toString("base64"));
  const {defaults} = JSON.parse(parts.find(([, file]) => file === "manifest.json")[2]);
  const abort = new AbortController();
  let tap, saves = 0;
  const nodes = { "#plus": { addEventListener: (_, fn) => { tap = fn; } }, "#value": {}, "#state": {} };
  const ctx = {
    root: { querySelector: selector => nodes[selector] },
    signal: abort.signal,
    snapshot: { revision: 0, ...defaults },
    async save({baseRevision, settings, data}) {
      saves++;
      if (saves === 2) throw {code:"CONFLICT", current:{revision:3, settings, data:{n:8}}};
      if (saves === 3) throw {code:"IO_ERROR"};
      return {revision:baseRevision + 1, settings, data};
    }
  };
  example.mount(ctx);
  assert.equal(saves, 0);
  await tap();
  assert.equal(nodes["#value"].textContent, "1");
  await tap();
  assert.equal(nodes["#value"].textContent, "8");
  example.update(ctx.snapshot);
  await tap();
  assert.equal(nodes["#value"].textContent, "8");
  assert.equal(nodes["#plus"].disabled, false);
  await tap();
  assert.equal(nodes["#value"].textContent, "9");
  abort.abort();
  example.unmount();
  await tap();
  assert.equal(saves, 4);
});
