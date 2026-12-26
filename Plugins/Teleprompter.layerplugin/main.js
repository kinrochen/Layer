let current = null;
const SAMPLE = "欢迎来到今天的拍摄现场。\n第一步，把视线放到镜头附近，跟着左侧的标记朗读。\n语速快了，可以拖动下方的速度滑块。\n说错一句也没关系，点「重读本段」，我们从这里再来一次。\n准备好后，点「编辑稿件」换成自己的稿子。";
const clamp = (n, min, max) => Math.min(max, Math.max(min, n));
const live = v => v === current && !v.ctx.signal.aborted && !v.closed;
const paragraphs = text => text.split(/\r\n?|\n/).map(t => t.trim()).filter(Boolean);

// Reserve enough space for the longest position, even if editing starts at zero.
function fits(script) {
  if (script.length > 32768) return false;
  const full = { settings: { font: 48, speed: 20 }, data: { script, paragraph: 32768, offset: 10000 } };
  return new TextEncoder().encode(JSON.stringify(full)).length <= 32768;
}

function status(v, text, error = false) {
  v.ui.status.textContent = text;
  v.ui.status.dataset.error = error ? "yes" : "no";
}

function notice(v, message, action = "") {
  const e = v.ui;
  e.message.textContent = message;
  e.retry.textContent = action;
  e.retry.hidden = !action;
  e.dismiss.hidden = v.failed;
  e.notice.hidden = false;
}

function sync(v, snapshot, conflict = false) {
  const e = v.ui;
  const draft = e.script.value;
  if (v.latest && draft !== v.latest.data.script && draft !== snapshot.data.script) v.recovery = draft;
  const editing = v.latest && !e.editor.hidden;
  stop(v);
  clearTimeout(v.delay);
  v.latest = snapshot;
  v.queued = v.failed = v.composing = false;
  e.notice.hidden = true;
  e.font.value = snapshot.settings.font;
  e.speed.value = snapshot.settings.speed;
  e.script.value = snapshot.data.script;
  v.paragraph = snapshot.data.paragraph;
  v.offset = snapshot.data.offset;
  show(v, editing || !e.script.value.trim());
  status(v, "");
  if (v.recovery != null) notice(v, "另一处已更新，已显示新稿。", "取回草稿");
  else if (conflict) notice(v, "另一处已更新，请核对后再操作。");
}

// The UI stays responsive during a write. A newer shared edit cancels pending
// local writes and preserves the unstored script for explicit recovery.
async function save(v) {
  clearTimeout(v.delay);
  if (!live(v) || v.failed || v.composing || !v.valid) return;
  v.queued = true;
  if (v.writing) return;
  v.writing = true;
  try {
    while (live(v) && v.queued && !v.failed && !v.composing && v.valid) {
      v.queued = false;
      const e = v.ui, base = v.latest;
      const settings = { font: Number(e.font.value), speed: Number(e.speed.value) };
      const data = { script: e.script.value, paragraph: v.paragraph, offset: v.offset };
      if (settings.font === base.settings.font && settings.speed === base.settings.speed &&
          data.script === base.data.script && data.paragraph === base.data.paragraph && data.offset === base.data.offset) {
        status(v, v.playing ? "空格暂停" : "已保存");
        continue;
      }
      status(v, v.playing ? "空格暂停" : "保存中…");
      try {
        const result = await v.ctx.save({ baseRevision: base.revision, settings, data });
        if (!live(v) || base !== v.latest) continue;
        v.latest = result;
        if (v.valid && data.script === e.script.value && !v.composing) status(v, v.playing ? "空格暂停" : "已保存");
      } catch (error) {
        if (!live(v) || base !== v.latest) continue;
        if (error?.code === "CONFLICT" && error.current?.revision > base.revision) {
          sync(v, error.current, true);
          continue;
        }
        stop(v);
        status(v, "未保存", true);
        if (error?.code === "CLOSED") {
          v.closed = true;
          notice(v, "会话已关闭，请重新打开提词器。");
        } else if (error?.code === "TOO_LARGE" || error?.code === "INVALID") {
          show(v, true);
          notice(v, "未保存，请缩短或修正稿件。");
        } else {
          v.failed = true;
          notice(v, "未保存，请在离开前重试。", "重试");
        }
      }
    }
  } finally {
    v.writing = false;
  }
}

function inspect(v) {
  const e = v.ui, script = e.script.value;
  v.valid = fits(script);
  e.count.textContent = !v.valid ? "请缩短稿件" : script ? Array.from(script).length + " 字" : "换行分段";
  e.sample.hidden = !!script;
  e.read.disabled = !v.valid || !script.trim();
  if (!v.valid) status(v, "超过 32 KiB，未保存", true);
}

function edited(v) {
  v.paragraph = v.offset = 0;
  inspect(v);
  clearTimeout(v.delay);
  if (!v.valid) return;
  status(v, "未保存");
  v.delay = setTimeout(() => save(v), 450);
}

function show(v, editing) {
  const e = v.ui;
  inspect(v);
  e.editor.hidden = !editing;
  e.reader.hidden = e.edit.hidden = Boolean(editing);
  if (editing) {
    e.position.textContent = "口播稿";
    return;
  }
  const lines = paragraphs(e.script.value);
  v.paragraph = clamp(v.paragraph, 0, lines.length - 1);
  e.tape.replaceChildren(...lines.map(text => {
    const span = e.tape.ownerDocument.createElement("span");
    span.textContent = text;
    return span;
  }));
  measure(v);
}

// Persist a paragraph and its fractional position rather than viewport pixels.
// The same point then survives resizing, changing type size and reopening.
function measure(v) {
  const e = v.ui;
  if (!live(v) || e.reader.hidden) return;
  e.rate.textContent = (e.speed.value / 10).toFixed(1) + "×";
  e.size.textContent = e.font.value;
  e.tape.style.fontSize = e.font.value + "px";
  v.starts = Array.from(e.tape.children, line => line.offsetTop);
  v.end = Math.max(1, e.tape.offsetHeight - e.font.value * .75);
  v.starts.push(v.end);
  const p = v.paragraph;
  position(v, v.starts[p] + (v.starts[p + 1] - v.starts[p]) * v.offset / 10000);
}

function position(v, pixels) {
  const e = v.ui, starts = v.starts;
  v.y = clamp(pixels, 0, v.end);
  let p = v.paragraph;
  while (p > 0 && v.y < starts[p]) p--;
  while (p < starts.length - 2 && v.y >= starts[p + 1]) p++;
  v.paragraph = p;
  v.offset = v.y === v.end ? 10000 : Math.min(9999, Math.round(10000 * (v.y - starts[p]) / (starts[p + 1] - starts[p])));
  e.tape.style.transform = "translateY(" + -v.y + "px)";
  e.progress.style.transform = "scaleX(" + v.y / v.end + ")";
  const label = "第 " + (p + 1) + " / " + (starts.length - 1) + " 段";
  if (e.position.textContent !== label) {
    e.position.textContent = label;
    e.prev.disabled = p === 0;
    e.next.disabled = p === starts.length - 2;
  }
  if (!v.playing) e.play.textContent = v.y === v.end ? "重播" : v.y > 0 ? "继续" : "播放";
}

function stop(v) {
  if (v.playing) cancelAnimationFrame(v.frame);
  v.playing = false;
  v.ui.play.textContent = v.y === v.end ? "重播" : v.y > 0 ? "继续" : "播放";
}

function toggle(v) {
  if (!live(v) || !v.ui.editor.hidden || v.failed) return;
  const e = v.ui;
  e.stage.focus();
  if (v.playing) {
    stop(v);
    void save(v);
    return;
  }
  if (v.y === v.end) {
    position(v, 0);
    void save(v);
  }
  v.playing = true;
  e.play.textContent = "暂停";
  status(v, "空格暂停");
  let last, checkpoint;
  function tick(now) {
    if (!live(v) || !v.playing) return;
    if (last == null) checkpoint = last = now;
    const elapsed = clamp(now - last, 0, 100);
    last = now;
    // At 1×, one 1.5em line passes the cue in three seconds.
    position(v, v.y + elapsed * e.font.value * e.speed.value / 20000);
    if (v.y === v.end) {
      stop(v);
      void save(v);
      return;
    }
    if (now - checkpoint >= 3000) {
      checkpoint = now;
      void save(v);
    }
    v.frame = requestAnimationFrame(tick);
  }
  v.frame = requestAnimationFrame(tick);
}

/** @param {LayerV1.Context} ctx */
export function mount(ctx) {
  const ui = Object.fromEntries(Array.from(ctx.root.querySelectorAll("[id]"), el => [el.id, el]));
  const v = current = { ctx, ui };
  sync(v, ctx.snapshot);
  const on = (el, name, fn) => el.addEventListener(name, event => {
    if (live(v)) fn(event);
  }, { signal: ctx.signal });
  on(ui.script, "compositionstart", () => { v.composing = true; });
  on(ui.script, "compositionend", () => { v.composing = false; edited(v); });
  on(ui.script, "input", event => { if (!event.isComposing && !v.composing) edited(v); });
  on(ui.script, "change", () => save(v));
  on(ui.sample, "click", () => {
    ui.script.value = SAMPLE;
    edited(v);
    ui.read.click();
  });
  on(ui.read, "click", () => {
    if (v.composing || ui.read.disabled) return;
    show(v, false);
    ui.stage.focus();
    void save(v);
  });
  on(ui.edit, "click", () => {
    stop(v);
    void save(v);
    show(v, true);
    ui.script.focus();
  });
  on(ui.speed, "input", () => { ui.rate.textContent = (ui.speed.value / 10).toFixed(1) + "×"; });
  on(ui.font, "input", () => measure(v));
  for (const control of [ui.speed, ui.font]) on(control, "change", () => save(v));
  on(ui.play, "click", () => toggle(v));
  on(ui.stage, "click", () => toggle(v));
  on(ui.stage, "wheel", event => {
    if (!event.deltaY || event.ctrlKey || event.metaKey) return;
    event.preventDefault();
    stop(v);
    const unit = event.deltaMode === 1 ? Number(ui.font.value) * 1.5 : event.deltaMode === 2 ? ui.stage.clientHeight : 1;
    position(v, v.y + event.deltaY * unit);
    clearTimeout(v.delay);
    v.delay = setTimeout(() => save(v), 180);
  });
  on(ui.prompter, "keydown", event => {
    if (event.key !== " " || event.isComposing || event.altKey || event.ctrlKey || event.metaKey ||
        ui.reader.hidden || (event.target.tagName === "BUTTON" && event.target !== ui.stage && event.target !== ui.play)) return;
    event.preventDefault();
    if (!event.repeat) toggle(v);
  });
  for (const [button, delta] of [[ui.reset, -Infinity], [ui.prev, -1], [ui.repeat, 0], [ui.next, 1]]) {
    on(button, "click", () => {
      stop(v);
      position(v, v.starts[clamp(v.paragraph + delta, 0, v.starts.length - 2)]);
      ui.stage.focus();
      void save(v);
    });
  }
  on(ui.dismiss, "click", () => { ui.notice.hidden = true; v.recovery = null; });
  on(ui.retry, "click", () => {
    v.failed = false;
    ui.notice.hidden = true;
    if (v.recovery != null) {
      ui.script.value = v.recovery;
      v.recovery = null;
      v.paragraph = v.offset = 0;
      stop(v);
      show(v, true);
      if (v.valid) status(v, "草稿未保存");
      ui.script.focus();
    } else void save(v);
  });
  v.resize = new ResizeObserver(() => measure(v));
  v.resize.observe(ui.stage);
}

export function update(snapshot) {
  if (current && live(current) && snapshot.revision > current.latest.revision) sync(current, snapshot);
}

export function unmount() {
  if (!current) return;
  stop(current);
  clearTimeout(current.delay);
  current.resize.disconnect();
  current = null;
}
