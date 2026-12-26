// Capture the actual bundled plugin at fixed timestamps. No real Layer data or network.
const fs = require("node:fs");
const path = require("node:path");
const assert = require("node:assert/strict");
const root = path.resolve(__dirname, "../..");
const { chromium } = require(require.resolve("playwright-core", {
  paths: [root, path.join(root, ".work/site-check")],
}));
const out = path.join(root, ".work/promo/train");
const read = name => fs.readFileSync(path.join(root, "Plugins/NightTrain.layerplugin", name), "utf8");
const { size, defaults } = JSON.parse(read("manifest.json"));
const fps = 30;

async function capture() {
  fs.mkdirSync(out, { recursive: true });
  const browser = await chromium.launch({
    executablePath: process.env.CHROME_PATH || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    headless: true,
  });
  try {
    const page = await browser.newPage({
      viewport: { width: size.width, height: size.height },
      deviceScaleFactor: 2.5, locale: "zh-CN", colorScheme: "light", offline: true,
    });
    // Light appearance and shell gradient from Canvas/PluginRuntime.swift.
    await page.setContent(`<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><style>
      :root { --layer-text:#172334; --layer-secondary:#425671; --layer-control:#ffffffb3;
        --layer-stroke:rgba(26,48,89,.19); --layer-accent:#155db6;
        background:linear-gradient(150deg,#f3f6fa,#e5ebf2); }
      body { margin:0; }
      ${read("style.css")}
    </style></head><body><div id="root">${read("view.html")}</div></body></html>`);
    const position = await page.evaluate(async ({ code, settings, data }) => {
      const plugin = await import(URL.createObjectURL(new Blob([code], { type: "text/javascript" })));
      const epoch = new Date(2026, 8, 18, 17, 30).valueOf();
      Date.now = () => epoch;
      // Advance the plugin's frame pump explicitly. Its clock and parallax both use Date.now.
      let next;
      window.requestAnimationFrame = callback => { next = callback; return 1; };
      window.advanceRide = (i, rate) => {
        Date.now = () => epoch + Math.round(1000 * i / rate);
        next(i * 40); // One draw per sample, respecting the native 40 ms frame throttle.
      };
      const task = "写影展邀请函";
      plugin.mount({
        root: document.getElementById("root"), signal: new AbortController().signal,
        snapshot: { settings, data: { ...data, task }, revision: 0 },
        save: async ({ settings, data, baseRevision }) => ({ settings, data, revision: baseRevision + 1 }),
      });
      await document.fonts.ready;
      const r = document.getElementById("go").getBoundingClientRect();
      return [(r.x + r.width / 2) / innerWidth, (r.y + r.height / 2) / innerHeight];
    }, { code: read("main.js"), ...defaults });
    console.log("Depart button center", position);
    const save = frame => page.screenshot({ path: path.join(out, frame + ".png") });
    await save("ready");
    const task = await page.evaluate(() => document.getElementById("task").value);
    for (let i = 0; i <= task.length; ++i) {
      await page.evaluate(value => { document.getElementById("task").value = value; }, task.slice(0, i));
      await save("ready-" + (i || "empty"));
    }
    await page.evaluate(() => document.getElementById("go").click());
    for (let i = 0; i <= 9.5 * fps; ++i) {
      const countdown = await page.evaluate(([index, rate]) => {
        window.advanceRide(index, rate);
        return document.getElementById("countdown").textContent;
      }, [i, fps]);
      const seconds = 25 * 60 - Math.floor(i / fps);
      assert.equal(countdown, Math.floor(seconds / 60) + ":" + String(seconds % 60).padStart(2, "0"));
      await save(i);
      if (i % fps === 0) console.log(i, countdown);
    }
  } finally {
    await browser.close();
  }
}
capture().catch(error => { console.error(error); process.exitCode = 1; });
