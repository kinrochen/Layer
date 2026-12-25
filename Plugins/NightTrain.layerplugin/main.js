// Night Train for Layer. Only complete user edits go to disk. The clock is derived,
// so a view can disappear between any two frames without keeping a background timer.
const LINES = {
  coast: { name: "日本海岸线", from: "镰仓", to: "江之岛", ink: "#27527b", seed: 151 },
  snow:  { name: "北海道雪原", from: "小樽", to: "札幌", ink: "#20657b", seed: 274 },
  alps:  { name: "瑞士山谷", from: "采尔马特", to: "布里格", ink: "#286150", seed: 93 },
  tokyo: { name: "深夜东京", from: "新宿", to: "浅草", ink: "#774475", seed: 71 },
  mars:  { name: "火星荒原", from: "奥林帕斯", to: "水手谷", ink: "#a64627", seed: 824 }
};
const PRESETS = [25, 45, 60];
const LIMIT = 40;
const clamp = (x, a, b) => Math.max(a, Math.min(x, b));
const pad = x => String(x).padStart(2, "0");
const validLine = x => typeof x === "string" && Object.hasOwn(LINES, x);
const validDuration = x => Number.isInteger(x) && x >= 1 && x <= 180;
const text = (x, max) => typeof x === "string" ? x.replace(/[\u0000-\u001f]/g, " ").trim().slice(0, max).replace(/[\ud800-\udbff]$/, "") : "";

function clock(t) {
  const d = new Date(t);
  return pad(d.getHours()) + ":" + pad(d.getMinutes());
}
function day(t) {
  const d = new Date(t);
  return d.getFullYear() + "." + pad(d.getMonth() + 1) + "." + pad(d.getDate());
}
function remainingText(ms) {
  const secs = Math.ceil(ms / 1000);
  const hrs = Math.floor(secs / 3600);
  return (hrs ? hrs + ":" : "") + pad(Math.floor(secs / 60) % 60) + ":" + pad(secs % 60);
}

function timing(ride, now) {
  if (!ride) return { phase: "idle", progress: 0, elapsed: 0 };
  const length = ride.minutes * 60000;
  const remaining = clamp(ride.left ?? (ride.end - now), 0, length);
  const phase = !remaining ? "arrived" : ride.left != null ? "paused" : "running";
  return { phase, remaining, elapsed: length - remaining, progress: 1 - remaining / length };
}

// Pure transitions also drive the native and headless tests. Arrival is represented
// by the persisted deadline until the user files their ticket. No mount-time writes.
function advance(state, command, now) {
  const { settings, data } = state;
  const ride = data.ride;
  const { phase, remaining } = timing(ride, now);
  const next = (patch, prefs) => ({ settings: { ...settings, ...prefs }, data: { ...data, ...patch } });
  switch (command.type) {
    case "setup":
    case "start": {
      if (phase !== "idle") break;
      const { line, minutes } = command;
      if (!validLine(line) || !validDuration(minutes)) break;
      const task = text(command.task, 40);
      if (command.type === "setup") {
        if (task === data.task && line === settings.line && minutes === settings.minutes) break;
        return next({ task }, { line, minutes });
      }
      return next({ task, ride: { line, minutes, task, start: now, end: now + minutes * 60000, left: null, memo: "" } }, { line, minutes });
    }
    case "clock": return next({}, { clock: !settings.clock });
    case "pause":
      if (phase === "running") return next({ ride: { ...ride, left: remaining } });
      if (phase === "paused") return next({ ride: { ...ride, end: now + remaining, left: null } });
      break;
    case "cancel":
      if (phase === "running" || phase === "paused") return next({ ride: null });
      break;
    case "memo":
    case "collect": {
      if (phase !== "arrived") break;
      const memo = text(command.memo, 72);
      if (command.type === "memo") return memo === ride.memo ? state : next({ ride: { ...ride, memo } });
      const count = data.count + 1;
      const ticket = { line: ride.line, task: ride.task, minutes: ride.minutes, start: ride.start, end: ride.end, memo, id: count };
      return next({ task: "", ride: null, count, tickets: [ticket, ...data.tickets].slice(0, LIMIT) });
    }
    case "repeat": {
      const ticket = data.tickets.find(t => t.id === command.id);
      if (phase === "idle" && ticket) return next({ task: ticket.task }, { line: ticket.line, minutes: ticket.minutes });
      break;
    }
  }
  return state;
}

let current = null;

function installSnapshot(v, snapshot) {
  v.snapshot = snapshot;
  v.state = { settings: snapshot.settings, data: snapshot.data };
  v.failed = false;
  v.book = false;
  v.stopping = false;
  v.manual = !PRESETS.includes(snapshot.settings.minutes);
  v.el.task.value = snapshot.data.task;
  v.el.memo.value = snapshot.data.ride?.memo ?? "";
  v.el.minutes.value = snapshot.settings.minutes;
  v.el.notice.hidden = true;
  refresh(v);
}

function notice(v, message, retry = false) {
  v.el.notice.hidden = false;
  v.el.message.textContent = message;
  v.el.retry.hidden = !retry;
  v.el.dismiss.textContent = retry ? "撤销未保存的修改" : "知道了";
}

function live(v) { return current === v && !v.ctx.signal.aborted; }

// One save in flight. Quick successive changes (e.g. blur then Depart) are coalesced.
// Never rebase a local edit onto a newer shared snapshot without user confirmation.
async function flush(v) {
  if (v.writing || v.failed || !live(v)) return;
  v.writing = true;
  v.el.train.setAttribute("aria-busy", "true");
  try {
    while (live(v) && !v.failed) {
      const pending = v.state;
      const revision = v.snapshot.revision;
      try {
        const result = await v.ctx.save({ ...pending, baseRevision: revision });
        if (!live(v) || revision !== v.snapshot.revision) break;
        v.snapshot = result;
        if (v.state === pending) break;
      } catch (error) {
        if (!live(v) || revision !== v.snapshot.revision) break;
        if (error?.code === "CONFLICT" && error.current) {
          installSnapshot(v, error.current);
          notice(v, "另一处刚刚修改了行程。已显示最新内容，请重新操作。");
        } else if (error?.code === "CLOSED") {
          v.failed = true;
          notice(v, "行程已关闭，修改未保存。请重新打开插件。");
        } else {
          v.failed = true;
          notice(v, "修改尚未保存，请在离开前重试。", true);
        }
        break;
      }
    }
  } finally {
    v.writing = false;
    if (live(v)) v.el.train.setAttribute("aria-busy", "false");
  }
}

function act(v, command) {
  if (!live(v) || v.failed) return;
  const next = advance(v.state, command, Date.now());
  if (next === v.state) { refresh(v); return; }
  v.state = next;
  if (["cancel", "collect", "repeat", "start"].includes(command.type)) {
    v.book = v.stopping = false;
    v.el.memo.value = "";
    v.el.task.value = next.data.task;
    v.manual = !PRESETS.includes(next.settings.minutes);
    v.el.minutes.value = next.settings.minutes;
  }
  refresh(v);
  void flush(v);
}

function setup(v, start = false) {
  const minutes = v.manual ? Number(v.el.minutes.value) : v.state.settings.minutes;
  if (!validDuration(minutes)) {
    notice(v, "请输入 1 到 180 之间的整数分钟。");
    v.el.minutes.focus();
    return;
  }
  if (!v.failed) v.el.notice.hidden = true;
  act(v, { type: start ? "start" : "setup", task: v.el.task.value, line: v.el.line.value, minutes });
}

function fillBook(v) {
  const { tickets } = v.state.data, e = v.el;
  v.index = clamp(v.index, 0, Math.max(0, tickets.length - 1));
  const item = tickets[v.index];
  e.number.textContent = item ? (tickets.length - v.index) + " / " + tickets.length : "车票夹";
  e.past.disabled = v.index + 1 >= tickets.length;
  e.next.disabled = !v.index;
  e.again.hidden = e.stub.hidden = !item;
  e.empty.hidden = !!item;
  if (!item) return;
  const route = LINES[item.line];
  e.stub.style.setProperty("--ink", route.ink);
  e.stubLine.textContent = route.name;
  e.date.textContent = day(item.end);
  e.origin.textContent = route.from;
  e.dest.textContent = route.to;
  e.times.textContent = clock(item.start) + " — " + clock(item.end);
  e.length.textContent = item.minutes + " 分钟";
  e.subject.textContent = item.task || "自由专注";
  e.subject.title = e.subject.textContent;
  e.subject.scrollTop = e.note.scrollTop = 0;
  e.note.hidden = !item.memo;
  e.note.textContent = item.memo;
  e.code.textContent = "NT " + String(item.id).padStart(3, "0");
  glyph(e.stub.querySelector("canvas"), "rail", route.ink);
}

function refresh(v) {
  const e = v.el;
  const { settings, data } = v.state;
  const { ride } = data, line = ride?.line ?? settings.line, route = LINES[line];
  const phase = timing(ride, Date.now()).phase;
  const aboard = phase === "paused" || phase === "running";
  if (!v.book && v.phase !== phase) {
    const words = { running: "列车已出发", paused: "行程暂停", arrived: "已到达" + route.to, idle: "" };
    e.announce.textContent = words[phase];
  }
  v.phase = phase;
  e.train.dataset.phase = v.book ? "book" : phase;
  e.wallet.hidden = !v.book;
  e.console.hidden = v.book;
  e.setup.hidden = phase !== "idle";
  e.aboard.hidden = !aboard;
  e.finish.hidden = phase !== "arrived";
  e.line.value = line;
  e.line.disabled = phase !== "idle";
  e.routeName.textContent = route.name;
  e.book.hidden = aboard || phase === "arrived";
  e.watch.hidden = !aboard;
  e.watchText.textContent = settings.clock ? "看风景" : "看时间";
  e.watch.setAttribute("aria-label", settings.clock ? "隐藏倒计时" : "显示倒计时");
  e.pauseText.textContent = phase === "paused" ? "继续" : "暂停";
  e.working.textContent = ride?.task || "自由专注";
  e.arrivedTask.textContent = e.working.textContent;
  e.working.title = e.arrivedTask.title = e.working.textContent;
  e.confirm.hidden = !v.stopping;
  e.rideActions.hidden = v.stopping;
  e.pick.hidden = v.manual;
  e.manual.hidden = !v.manual;
  for (const button of v.presets) button.setAttribute("aria-pressed", String(+button.dataset.minutes === settings.minutes));
  e.from.textContent = route.from;
  e.to.textContent = route.to;
  e.track.hidden = !aboard || !settings.clock;
  e.stations.hidden = aboard && settings.clock;
  e.countdown.hidden = !e.stations.hidden;
  if (v.book) fillBook(v);
  v.painted = false;
  tick(v);
  schedule(v);
}

function tick(v) {
  if (!live(v)) return;
  const e = v.el, now = Date.now();
  const { settings, data } = v.state;
  const ride = data.ride;
  const time = timing(ride, now);
  if (time.phase !== v.phase) {
    v.stopping = false;
    refresh(v);
    return;
  }
  const route = LINES[settings.line];
  let eta;
  if (!ride) eta = "预计 " + clock(now + settings.minutes * 60000) + " 到站";
  else if (time.phase === "paused") eta = "已暂停";
  else if (time.phase === "arrived") eta = "已到站  " + clock(ride.end);
  else eta = settings.clock ? route.to + " · " + clock(ride.end) + " 到站" : "行驶中";
  if (e.eta.textContent !== eta) e.eta.textContent = eta;
  if (!e.countdown.hidden) {
    const label = remainingText(time.remaining);
    if (e.countdown.textContent !== label) {
      e.countdown.textContent = label;
      e.distance.style.width = (100 * time.progress).toFixed(3) + "%";
      e.track.setAttribute("aria-valuenow", Math.floor(100 * time.progress));
    }
  }
  if (!v.painted || (v.phase === "running" && !v.reduced.matches)) draw(v, time);
}

function schedule(v) {
  clearTimeout(v.timer);
  cancelAnimationFrame(v.frame);
  if (!live(v) || v.doc.hidden || v.book) return;
  const running = v.phase === "running";
  if (running && !v.reduced.matches) {
    const frame = stamp => {
      if (!live(v) || v.doc.hidden || v.phase !== "running" || v.book || v.reduced.matches) return;
      v.frame = requestAnimationFrame(frame);
      if (stamp - v.lastFrame < 1000 / 25 - 1) return;
      v.lastFrame = stamp;
      tick(v);
    };
    v.frame = requestAnimationFrame(frame);
  } else if (running || v.phase === "idle") {
    const interval = running ? 1000 : 60000;
    v.timer = setTimeout(() => {
      tick(v);
      if (v.phase !== "running" || v.reduced.matches) schedule(v);
    }, interval - Date.now() % interval + 12);
  }
}

export function mount(ctx) {
  if (current) unmount();
  const el = Object.fromEntries(Array.from(ctx.root.querySelectorAll("[id]"), node => [node.id, node]));
  const v = current = { ctx, el, doc: ctx.root.ownerDocument, presets: ctx.root.querySelectorAll("[data-minutes]"),
    reduced: matchMedia("(prefers-reduced-motion: reduce)"), lastFrame: -Infinity, index: 0 };
  const on = (node, event, fn) => node.addEventListener(event, fn, { signal: ctx.signal });
  const click = (id, fn) => on(el[id], "click", fn);
  for (const glyphCanvas of ctx.root.querySelectorAll("[data-icon]")) {
    const ink = glyphCanvas.closest("#collect") ? "#412611" : glyphCanvas.dataset.icon === "pencil" ? "#8294ad" : "#fff";
    glyph(glyphCanvas, glyphCanvas.dataset.icon, ink);
  }
  for (const button of v.presets) on(button, "click", () => {
    act(v, { type: "setup", minutes: +button.dataset.minutes, task: el.task.value, line: el.line.value });
  });
  on(el.line, "change", () => setup(v));
  on(el.task, "change", () => setup(v));
  on(el.minutes, "change", () => setup(v));
  on(el.memo, "change", () => act(v, { type: "memo", memo: el.memo.value }));
  for (const field of [el.task, el.minutes, el.memo]) on(field, "keydown", event => {
    if (event.key !== "Enter" || event.isComposing || event.repeat || event.keyCode === 229) return;
    event.preventDefault();
    if (field === el.memo) el.collect.click();
    else if (v.phase === "idle") setup(v, true);
  });
  click("custom", () => {
    v.manual = true;
    el.minutes.value = v.state.settings.minutes;
    refresh(v);
    el.minutes.select();
  });
  click("presets", () => {
    v.manual = false;
    if (!v.failed) el.notice.hidden = true;
    act(v, { type: "setup", minutes: 25, task: el.task.value, line: el.line.value });
  });
  click("go", () => setup(v, true));
  click("pause", () => act(v, { type: "pause" }));
  click("watch", () => act(v, { type: "clock" }));
  click("stop", () => { v.stopping = true; refresh(v); });
  click("stay", () => { v.stopping = false; refresh(v); });
  click("end", () => act(v, { type: "cancel" }));
  click("collect", () => act(v, { type: "collect", memo: el.memo.value }));
  click("book", () => { v.book = true; v.index = 0; refresh(v); });
  click("past", () => { v.index++; fillBook(v); });
  click("next", () => { v.index--; fillBook(v); });
  click("back", () => { v.book = false; refresh(v); });
  click("again", () => act(v, { type: "repeat", id: v.state.data.tickets[v.index]?.id }));
  click("retry", () => { el.notice.hidden = true; v.failed = false; void flush(v); });
  click("dismiss", () => {
    if (v.failed) installSnapshot(v, v.snapshot);
    else el.notice.hidden = true;
  });
  on(v.doc, "visibilitychange", () => { if (!v.doc.hidden) tick(v); schedule(v); });
  on(v.reduced, "change", () => refresh(v));
  v.resize = new ResizeObserver(() => {
    if (live(v)) { v.painted = false; tick(v); }
  });
  v.resize.observe(el.window);
  installSnapshot(v, ctx.snapshot);
}

export function update(snapshot) {
  const v = current;
  if (!v || !live(v) || snapshot.revision <= v.snapshot.revision) return;
  const pending = v.writing || v.failed;
  installSnapshot(v, snapshot);
  if (pending) notice(v, "已同步另一处的行程，请重新确认本次修改。");
}

export function unmount() {
  const v = current;
  if (!v) return;
  current = null;
  v.resize.disconnect();
  clearTimeout(v.timer);
  cancelAnimationFrame(v.frame);
  v.scene = null;
}

// Original vector scenery. Distances are in an artboard of 1000 × 500 units.
// Paint the detailed plates once, then move the nearer ones faster than the horizon.
const TAU = Math.PI * 2;
function rng(seed) {
  let n = seed >>> 0;
  return () => { n = (Math.imul(1664525, n) + 1013904223) >>> 0; return n / 4294967296; };
}
function rect(g,x,y,w,h,c) { g.fillStyle = c; g.fillRect(x,y,w,h); }
function oval(g,x,y,rx,ry,c) {
  g.beginPath(); g.ellipse(x,y,rx,ry,0,0,TAU); g.fillStyle = c; g.fill();
}
function path(g,pts) {
  g.beginPath(); g.moveTo(pts[0], pts[1]);
  for (let i=2; i<pts.length; i+=2) g.lineTo(pts[i],pts[i+1]);
}
function poly(g,pts,c) { path(g,pts); g.closePath(); g.fillStyle=c; g.fill(); }
function stroke(g,pts,c,w=1) { path(g,pts); g.strokeStyle=c; g.lineWidth=w; g.stroke(); }
function gradient(g,y,h,colors) {
  const grad=g.createLinearGradient(0,y,0,y+h);
  colors.forEach((c,i) => grad.addColorStop(i/(colors.length-1),c));
  return grad;
}
function glow(g,x,y,r,c) {
  const halo=g.createRadialGradient(x,y,0,x,y,r);
  halo.addColorStop(0,c); halo.addColorStop(1,c.slice(0,7)+"00");
  rect(g,x-r,y-r,2*r,2*r,halo);
}
function glyph(canvas,name,color) {
  canvas.width=canvas.height=88;
  const g=canvas.getContext("2d");
  g.scale(4,4);
  g.lineJoin=g.lineCap="round";
  g.lineWidth=1.65;
  g.fillStyle=g.strokeStyle=color;
  if (name==="ticket") {
    g.beginPath(); g.moveTo(4,4); g.lineTo(18,4); g.quadraticCurveTo(20,4,20,6); g.lineTo(20,8.5);
    g.arc(20,11,2.5,-Math.PI/2,Math.PI/2,true);
    g.lineTo(20,16); g.quadraticCurveTo(20,18,18,18); g.lineTo(4,18); g.quadraticCurveTo(2,18,2,16);
    g.lineTo(2,13.5); g.arc(2,11,2.5,Math.PI/2,-Math.PI/2,true); g.lineTo(2,6);
    g.quadraticCurveTo(2,4,4,4); g.stroke();
    for (const y of [6.5,10,13.5]) stroke(g,[13,y,13,y+1.5],color,1.45);
  } else if (name==="rail") {
    g.beginPath(); g.roundRect(4,2,14,15,3.6); g.stroke();
    g.beginPath(); g.roundRect(6.5,5,9,5,1.3); g.fill();
    for (const x of [7.6,14.4]) oval(g,x,13.5,1.15,1.15,color);
    stroke(g,[7,17,4,20],color,1.8); stroke(g,[15,17,18,20],color,1.8);
  } else if (name==="eye") {
    g.beginPath(); g.moveTo(1,11); g.bezierCurveTo(7,2,15,2,21,11);
    g.bezierCurveTo(15,20,7,20,1,11); g.stroke(); oval(g,11,11,3.1,3.1,color);
  } else {
    stroke(g,[3,18.5,4.3,14,15,3.4,18.7,7.1,8,17.7,3,18.5],color,1.65);
    stroke(g,[13,5.4,16.6,9],color,1.5);
    stroke(g,[12,18.5,19,18.5],color,1.6);
  }
}

function layer(doc,scale,width=1000,height=500) {
  const canvas=doc.createElement("canvas");
  canvas.width=Math.round(width*scale); canvas.height=Math.round(height*scale);
  const g=canvas.getContext("2d");
  g.scale(canvas.width/width,canvas.height/height);
  return g;
}
function ridge(g,r,y,amp,shade,phase=0,base=500) {
  const pts=[-1,base];
  let bump=0;
  for(let x=0;x<=1002;x+=3) {
    bump=bump*.87+(r()-.5)*amp*.12;
    pts.push(x,y+amp*(.62*Math.sin(x*.012+phase)+.25*Math.sin(x*.029+phase*2)+.13*Math.sin(x*.06))+bump);
  }
  pts.push(1002,base);
  poly(g,pts,shade);
}
function starfield(g,r,n,h) {
  for(let i=0;i<n;i++) {
    const x=r()*1000, y=r()*h, sz=.35+1.1*r();
    g.globalAlpha=(.25+.7*r())*(1-.7*y/h);
    oval(g,x,y,sz,sz,"#fff5d8");
    if(i%21===0) {
      glow(g,x,y,8,"#ffefc2a0");
      poly(g,[x-4,y,x-.7,y-.9,x,y-5,x+.7,y-.9,x+4,y,x+.7,y+1,x,y+5,x-.7,y+1],"#ffffff");
    }
  }
  g.globalAlpha=1;
}
function clouds(g,r,color,top,count) {
  for(let i=0;i<count;i++) {
    const x=r()*1160-90, y=top+r()*120, w=56+r()*280, h=3+r()*12;
    const pts=[x-w*.55,y];
    for(let j=0;j<=50;j++) {
      const t=j/50;
      pts.push(x+(t-.5)*w,y-h*Math.sin(t*Math.PI)*(.65+.16*Math.sin(t*12)+.21*Math.cos(t*23)+r()*.21));
    }
    pts.push(x+.68*w,y+.5,x+w*.17,y+h*.17,x-w*.25,y+h*.2);
    g.globalAlpha=.18+r()*.6;
    poly(g,pts,color);
    rect(g,x-.41*w,y+2,w*.74,.75,"#ffe4c18a");
  }
  g.globalAlpha=1;
}

const SKIES = {
  coast: ["#172b55","#425d92","#9382ac","#f29e95","#ffcd87","#fff5b4"],
  snow:  ["#091833","#163964","#276786","#548ba7","#acbdd1","#ffe2d5"],
  alps:  ["#29496c","#578aad","#95bcc9","#ffd3ad","#ffb693","#f79886"],
  tokyo: ["#10172f","#182654","#38447d","#725b98","#c87593","#ff9d72"],
  mars:  ["#221b36","#65314b","#bd5245","#ff884a","#ffd58a","#ffe3b6"]
};
function skies(g,r,line) {
  rect(g,0,0,1000,500,gradient(g,0,314,SKIES[line]));
  if (line==="snow") {
    for (let band=0;band<2;band++) {
      for(let x=0;x<1000;x+=2) {
        const f=x*.008+band*.38, y=117+band*24+Math.sin(f)*35+Math.sin(f*1.65)*19;
        const h=70+Math.sin(f*3)*27+r()*16;
        rect(g,x,y-h,2.1,h,gradient(g,y-h,h,["#46ffdc00","#4fffd112","#64ffd448","#5efac200"]));
      }
    }
  }
  starfield(g,r,line==="alps"?26:164,line==="coast"?152:211);
  if(line==="mars") {
    g.save();
    g.translate(722,144); g.rotate(-.26);
    glow(g,0,0,126,"#ffe9af65");
    oval(g,0,0,59,59,gradient(g,-57,115,["#fff5d4","#f5ae74","#cc6c51","#874254"]));
    g.save(); g.beginPath(); g.arc(0,0,59,0,TAU); g.clip();
    for(let i=0;i<21;i++) rect(g,-60,r()*115-57,120,r()*4,"#85304c24");
    g.restore();
    for(let i=0;i<8;i++){
      g.beginPath();g.ellipse(0,0,89+i*3,12+i*1.6,0,-1,Math.PI+1);
      g.strokeStyle=i===5?"#ffffff42":"#ffd099a4";g.lineWidth=1.5;g.stroke();
    }
    g.restore();
    oval(g,581,103,9,9,"#ffdeaa");
  } else {
    const [x,y,s]=({coast:[693,194,33],snow:[707,108,27],alps:[286,161,36],tokyo:[334,115,24]})[line];
    const night=line==="tokyo" || line==="snow";
    glow(g,x,y,night?95:184,night?"#e3f2ff70":"#ffb066da");
    glow(g,x,y,s*2,night?"#a1d4ff6b":"#ffe1a2c0");
    oval(g,x,y,s,s,night?"#fff6de":"#ffefbe");
    if(night) for(let i=0;i<9;i++) {
      const a=r()*TAU, d=r()*s*.69;
      oval(g,x+Math.cos(a)*d,y+Math.sin(a)*d,r()*4,2,"#e5cbb13d");
    }
  }
  clouds(g,r,line==="snow"?"#d5edff36":"#ffdbbb66",97,29);
  if(line==="coast" || line==="alps") {
    for(const [x,y,w] of [[492,111,13],[512,124,9],[540,117,7],[555,123,4]]) {
      g.beginPath();g.moveTo(x-w,y-3);g.quadraticCurveTo(x-3,y-3,x,y+2);
      g.quadraticCurveTo(x+2,y-2,x+w,y-5);g.strokeStyle="#3e395088";g.lineWidth=1.7;g.stroke();
    }
  }
}
function water(g,r,y,sun,colors) {
  rect(g,0,y,1000,500-y,gradient(g,y,160,colors));
  for(let i=0;i<1250;i++){
    const h=r()*155;
    rect(g,r()*1000,y+h,2+r()*(8+h*.36),.3+r()*1.3,r()>.46?"#fff4fa47":"#211e552e");
  }
  for(let i=0;i<330;i++) {
    const h=r()*120;
    const x=sun+(r()+r()+r()-1.5)*(36+h*1.16);
    g.globalAlpha=.15+r()*.7;
    rect(g,x,y+h,3+r()*h*.39,r()*1.6+.3,i%2?"#fff4c0":"#ffb598");
  }
  g.globalAlpha=1;
}
function pine(g,r,x,y,h,c,snow=false) {
  rect(g,x-h*.018,y-h*.8,h*.036,h*.8,c);
  for(let k=1;k<=6;k++) {
    const w=h*(.022+k*.032), peak=y-h+h*(k-1)*.111, base=peak+h*.32;
    poly(g,[x,peak,x+w*.54,base-h*.14,x+w,base-r()*2,x,base-h*.045,x-w*.92,base,x-w*.45,base-h*.14],c);
    if(snow) poly(g,[x,peak,x+w*.56,base-h*.118,x+w*.2,base-h*.126,x,peak+h*.135,x-w*.8,base-h*.06],"#cbdaeead");
  }
}
function cottage(g,r,x,y,w,c,roof,snow=false) {
  const h=w*(.55+r()*.42);
  rect(g,x,y-h,w,h,c);
  rect(g,x+w*.73,y-h,w*.27,h,"#080f2a3d");
  poly(g,[x-w*.11,y-h,x+w*.12,y-h-w*.28,x+w*.7,y-h-w*.28,x+w*1.11,y-h],roof);
  if (snow) poly(g,[x-w*.11,y-h,x+w*.12,y-h-w*.28,x+w*.7,y-h-w*.28,x+w*.9,y-h-w*.14,x+w*.1,y-h-w*.14],"#dceaff");
  for(let j=0;j<3;j++) {
    if(r()>.65) continue;
    const wx=x+w*(.13+j*.255), wy=y-h*.68;
    glow(g,wx,wy,w*.45,"#ff984b8a");
    rect(g,wx,wy,w*.12,h*.3,"#ffdb90");
  }
}
function lighthouse(g,x,y) {
  glow(g,x,y-56,42,"#ffba577a");
  poly(g,[x-10,y,x-5,y-49,x+5,y-49,x+10,y],"#fff2d2");
  poly(g,[x,y,x,y-49,x+5,y-49,x+10,y],"#a57c8a");
  rect(g,x-7,y-32,14,11,"#c55248");
  rect(g,x-10,y-51,20,4,"#40314a");
  rect(g,x-5,y-60,10,9,"#302537");rect(g,x-3,y-59,6,7,"#ffe394");
  poly(g,[x-9,y-60,x,y-68,x+9,y-60],"#c24639");
  stroke(g,[x,y-65,x,y-73],"#301f2e",1);
  const beam=g.createLinearGradient(x-178,0,x,0);
  beam.addColorStop(0,"#fff6b500");beam.addColorStop(1,"#fff7be92");
  poly(g,[x,y-56,x-188,y-48,x-188,y-20],beam);
  glow(g,x,y-56,14,"#ffeb9b");
}
function coast(g,r) {
  ridge(g,r,253,31,"#ab7d92",3);
  // Snow-cap and long volcanic shoulders silhouetted against sunset.
  poly(g,[0,270,130,239,220,209,303,163,345,129,366,130,372,127,381,128,405,154,454,192,520,223,673,272],
       gradient(g,126,155,["#66598a","#746890","#b587a1"]));
  poly(g,[221,209,303,163,345,129,366,130,372,127,381,128,405,154,454,192,389,158,405,181,379,159,376,166,369,156,356,177,352,162,332,180,342,156,302,187,324,160,281,189,291,178],
       gradient(g,130,76,["#ffddd1","#d7c2dc","#9b92bd"]));
  poly(g,[360,131,381,128,405,154,454,192,432,181,412,163,416,175,381,151,375,155],"#ffbf99");
  clouds(g,r,"#ffd0bf77",173,15);
  ridge(g,r,273,22,"#81678b",.56);
  ridge(g,r,288,15,"#645980",4);
  water(g,r,293,686,["#ffc690","#bf91a1","#6c6a97","#334e78"]);
  for(let i=0;i<150;i++) {
    const x=r()*1000;
    if (x<410 || x>855) rect(g,x,287+r()*6,1+r()*3,1.4,"#ffd697");
  }
  for (const [x,y,h] of [[494,331,17],[749,314,10],[615,348,27]]) {
    poly(g,[x-h*.28,y,x+h*.4,y,x+h*.28,y+3,x-h*.15,y+3],"#372e56");
    poly(g,[x,y-1,x,y-h,x+h*.32,y-2],"#ffefc9");
    stroke(g,[x,y-h-2,x,y],"#60455b",.85);
  }
}
function island(g,r) {
  const land=[0,289,100,307,162,319,228,326,317,349,452,378,518,390,0,422];
  poly(g,land,"#394068");
  for(let i=0;i<120;i++) {
    const x=r()*378;
    cottage(g,r,x,308+x*.20+r()*37,6+r()*14,i%3?"#45466a":"#6f526a","#303459");
  }
  poly(g,[0,320,153,355,231,350,366,392,598,429,0,460],"#242f54");
  // The village continues on the next tile. Match both headlands at the shore.
  poly(g,[747,340,818,326,833,314,881,305,962,280,1000,289,1000,422,968,401,947,377,913,365,843,361,891,347],"#394068");
  for(let i=0;i<33;i++){
    const x=835+r()*163;
    pine(g,r,x,319-(x-835)*.18,12+r()*29,"#343558");
  }
  poly(g,[891,367,924,356,937,344,981,337,1000,320,1000,460,980,433,976,409,937,388],"#242f54");
  for (const x of [0,1000]) {
    const border = rng(815);
    for (let k=-15; k<21; k+=4) pine(g,border,x+k,302+k*.18,20+border()*24,"#343558");
  }
  lighthouse(g,815,330);
  cottage(g,r,844,326,28,"#39334a","#9b4c4c");
  for (let i=0;i<33;i++) {
    rect(g,818+r()*181,328+r()*10,1+r()*3,1.7,"#ffda88");
    rect(g,812+r()*31,345+r()*46,r()*8,1.3,"#ffc79db3");
  }
}

function peak(g,r,x,y,w,h,c,light,shade) {
  const left=[x,y], right=[x,y], spine=[x,y];
  let jitter=0;
  for(let i=1;i<=37;i++) {
    const t=i/37;
    jitter=jitter*.83+(r()-.46)*.031;
    left.push(x-w*(t*.84+jitter),y+h*t);
    right.unshift(x+w*(t*.69+jitter*.6+r()*.035),y+h*t);
    spine.push(x-w*t*.22+(r()-.5)*.23*t*w,y+h*t);
  }
  poly(g,left.concat(right),c);
  poly(g,spine.concat(right),shade);
  let k=0;
  while(k<19) {
    const i=k*2;
    const sx=left[i], sy=left[i+1], t=r()*.38+.04;
    poly(g,[sx,sy,sx-w*t*1.1,sy+h*t*1.3,sx-w*t*.55,sy+h*t*.56,sx-w*t*.71,sy+h*t,
      sx-w*t*.25,sy+h*t*.52,sx+w*.055,sy+h*.052,x-w*k/180,sy],light);
    k+=1+r()*2|0;
  }
  poly(g,[x,y,x+w*.15,y+h*.2,x+w*.11,y+h*.18,x+w*.14,y+h*.32,x,y+h*.09,x-w*.086,y+h*.19,x-w*.056,y+h*.13],light);
}
function alpine(g,r,snow) {
  if(snow) {
    ridge(g,r,226,43,"#7b9cb6",.7);
    for(const [x,y] of [[776,170],[160,151],[450,185]]) peak(g,r,x,y,360,155,"#6991af","#c4dbe9","#59799d");
    ridge(g,r,276,36,"#466d8d",2);
    ridge(g,r,306,32,"#324a67",4);
    for(let x=0;x<=1000;x+=5) pine(g,r,x,332+Math.cos(x*.01)*19,r()*53+18,"#203957");
    ridge(g,r,341,25,gradient(g,300,144,["#87b1d4","#c4d6ee","#5f88b3"]),2);
  } else {
    for(const [x,y] of [[86,157],[394,144],[862,124]]) peak(g,r,x,y,295,168,"#836888","#ffd2ae","#63638c");
    peak(g,r,624,81,280,245,"#67617d","#ffe9c5","#444869");
    ridge(g,r,274,37,"#56617d",2);
    ridge(g,r,295,48,"#305066",.6);
    poly(g,[0,212,269,300,463,351,675,317,888,290,1000,204,1000,500,0,500],"#577369");
    ridge(g,r,352,19,gradient(g,308,126,["#c1b272","#749372","#396c63"]),4);
    poly(g,[508,338,531,337,470,356,643,363,575,401,534,400,609,366,414,363],"#bdd9d5");
  }
}
function village(g,r,snow) {
  for(let i=0;i<18;i++){
    const x=(r()<.6 ? 64+r()*284 : 715+r()*238);
    cottage(g,r,x,347+r()*21,15+23*r(),snow?"#42516f":"#e5b37e","#573640",snow);
  }
  if (snow) {
    poly(g,[0,389,181,358,379,390,711,337,1000,389,1000,498,0,498],"#91b2d6");
    for (const x of [114,182,652,722,825]) {
      const y=x>500?366:383;
      pine(g,r,x-36,y,83+r()*50,"#233a5d",true);
      cottage(g,r,x,y,54,"#50506b","#56394b",true);
      glow(g,x+12,y-22,38,"#ff9b3a77");
    }
    ridge(g,r,386,16,"#aec9e0",3);
    for(let i=0;i<88;i++) rect(g,r()*1000,402+r()*34,2+r()*25,.8,"#f0f8ff91");
  } else {
    for(let x=0;x<=1000;x+=14) {
      if(x<145 || x>768) pine(g,r,x,386,r()*95+60,"#274353");
    }
    const color="#594b48";
    rect(g,0,307,1000,13,"#8f6550");
    rect(g,0,306,1000,3,"#ffd89e");
    for(let i=0;i<10;i++) {
      const x=i*100;
      g.beginPath();g.moveTo(x,440);g.lineTo(x,317);g.lineTo(x+100,317);g.lineTo(x+100,440);
      g.lineTo(x+93,440);g.lineTo(x+93,375);g.arc(x+50,375,43,0,-Math.PI,true);
      g.lineTo(x+7,440);g.closePath();g.fillStyle=color;g.fill();
      rect(g,x+1,315,5,116,"#ba8057");
      rect(g,x,290,1.5,16,"#544c53");
    }
    rect(g,0,290,1000,1.6,color);rect(g,0,297,1000,1,color);
    for(let i=0;i<4;i++) {
      const x=320+i*79;
      rect(g,x,271,77,33,"#c03729");rect(g,x,271,77,4,"#ffd9aa");
      for(let k=0;k<6;k++) rect(g,x+6+11*k,281,9,11,"#ffddac");
    }
  }
}
function buildings(g,r,y,height,c,step) {
  let x=-4;
  while(x<1000) {
    const w=step*(3+r()*6), h=Math.floor((.1+r()*.9)*height/step)*step, top=y-h;
    rect(g,x,top,w,h,c);
    rect(g,x+w*.84,top,w*.16,h,"#050a284c");
    rect(g,x,top,w,1,"#b681ad6e");
    if(r()>.3) {
      rect(g,x+w*.3,top-5,w*.35,6,c);rect(g,x+w*.4,top-16,1,16,c);
      oval(g,x+w*.4,top-16,1.4,1.4,"#ff6a62");
    }
    for(let j=top+step;j<y-3;j+=step) {
      const col=r()>.5?"#ffe5a4":r()>.3?"#f29f8a":"#86c6ef";
      for(let i=x+3;i<x+w*.8;i+=step*.85) {
        if(r()>.54) continue;
        g.globalAlpha=.25+r()*.75;
        rect(g,i,j,step*.49,step*.37,col);
      }
    }
    g.globalAlpha=1;x+=w+1;
  }
}
function metropolis(g,r) {
  buildings(g,r,310,104,"#5a4d79",5);
  buildings(g,r,325,138,"#333866",7);
  const x=694;
  glow(g,x,182,116,"#ff512d51");
  for(const side of [-1,1]) {
    const edge=[x,91,x+side*5,140,x+side*14,222,x+side*32,274,x+side*64,322];
    stroke(g,edge,"#622a31",7);stroke(g,edge,"#ff9858",4.2);
    for(let i=0;i<15;i++){
      const y=136+11*i, d=3+Math.pow(i/14,2)*43;
      stroke(g,[x-d*side,y,x+d*side,y+10],"#ec623c",1.7);
      stroke(g,[x-d,y,x+d,y],"#ffb762",1.5);
    }
  }
  for(let i=0;i<7;i++) rect(g,x-2,71+i*8,4,8,i%2?"#fff2c6":"#ff6338");
  for(const [y,w] of [[157,24],[226,48]]) {
    rect(g,x-w/2,y,w,13,"#692642");rect(g,x-w/2,y+3,w,6,"#ffbd63");
    rect(g,x-w*.47,y+4,w*.95,2,"#fff9d9");glow(g,x,y,w,"#ff753073");
  }
  glow(g,x,70,12,"#ff543b");oval(g,x,70,2,2,"#ffdc91");
  buildings(g,r,347,79,"#192547",7);
  water(g,r,345,682,["#80548c","#424071","#222e50"]);
  for(let i=0;i<80;i++) {
    const x=r()*1000;
    for(let j=0;j<9;j++) rect(g,x+r()*9,346+r()*57,1+r()*6,1.2,i%2?"#f29ea98a":"#559ffff0");
  }
}
function district(g,r) {
  for (const x of [-4,98,875,944]) {
    const w=87, top=130+r()*107;
    rect(g,x,top,w,460,"#1c213a");
    for(let i=top+12;i<400;i+=15){
      rect(g,x-2,i-3,w+4,2,"#0e1533");
      for(let j=x+5;j<x+w-7;j+=11) rect(g,j,i,7,8,r()>.52?"#ffd7aa":r()>.4?"#6175ac":"#322f55");
    }
    const neon=x>885?"#94fafa":"#ff799d";
    rect(g,x+8,top+18,22,91,"#392643");stroke(g,[x+8,top+18,x+30,top+18,x+30,top+109,x+8,top+109,x+8,top+18],neon,2);
    g.fillStyle=neon; g.font="bold 15px sans-serif";g.textAlign="center";
    [...(x>885?"月光書店":"夜間喫茶")].forEach((ch,i)=>g.fillText(ch,x+19,top+37+i*20));
    glow(g,x+18,top+46,53,x>885?"#62c5fd50":"#f76a9960");
  }
  rect(g,0,380,1000,12,"#131c3e");
  for(let x=0;x<1000;x+=80) rect(g,x,373,5,60,"#191432");
  for(let x=0;x<1000;x+=31) {
    glow(g,x,375,14,"#ffa77191");rect(g,x,374,3,2,"#ffeeae");
  }
}
function canyon(g,r) {
  ridge(g,r,269,36,"#cc694b",5);
  poly(g,[0,210,81,177,149,176,164,168,229,168,244,231,283,242,359,291,625,321,900,283,1000,210,1000,500,0,500],"#a84939");
  poly(g,[0,211,90,190,145,187,144,236,181,261,216,310,0,301],"#773340");
  for(let i=0;i<80;i++) {
    const x=r()*236;
    rect(g,x,209+r()*63,r()*28,1+r()*4,"#ffd78f24");
  }
  ridge(g,r,308,12,gradient(g,295,126,["#ffa35a","#cc5133","#812535"]),2);
  for(let i=0;i<115;i++)rect(g,r()*1000,322+r()*90,2+r()*54,1+r()*2,"#f9c26c64");
  for(let i=0;i<3;i++) {
    const x=650+i*75;
    oval(g,x,333,43,34,"#5f3744");
    oval(g,x,333,42,32,gradient(g,295,38,["#fff7d6","#8e8187","#633c54"]));
    rect(g,x-42,332,85,38,"#e16c40");
    rect(g,x-31,321,62,6,"#513345");
    for(let j=0;j<5;j++) rect(g,x-27+j*12,322,8,3,"#ffd39f");
  }
  rect(g,850,216,3,121,"#623345");
  for(let i=0;i<6;i++) rect(g,843,228+i*6,17,2,"#6d3a47");
  glow(g,852,215,13,"#ffc552");oval(g,852,215,2,2,"#fff0d2");
}
function mesas(g,r) {
  for(const [x,y,w] of [[0,201,89],[201,264,64],[909,187,92]]) {
    poly(g,[x-w,397,x-w*.45,y+68,x-w*.36,y+10,x-w*.25,y+12,x,y,x+w*.48,y+3,x+w*.65,y+134,x+w,395],"#793136");
    poly(g,[x-w*.42,y+78,x-w*.34,y+13,x,y,x+w*.12,y+3,x-w*.15,y+25,x-w*.06,y+116,x+w*.4,389,x-w*.5,389],"#b44b33");
  }
  ridge(g,r,386,16,"#82303a",.3);
  for(let i=0;i<140;i++) {
    const x=r()*1000,y=382+r()*24,h=2+r()*10;
    poly(g,[x-h,y,x,y-h,x+h,y],"#60273b");
  }
}

function nearField(g,r,line) {
  const mars=line==="mars", night=line==="tokyo", snow=line==="snow";
  const c=mars?"#361c2e":snow?"#152441":"#0e1b32";
  if (!night && !mars) {
    for(let i=0;i<175;i++){
      const x=r()*1000, h=13+Math.sin(x*.022)*10+r()*14;
      oval(g,x,441,19,h,c);
      for(let j=0;j<7;j++) {
        const end=x+(r()-.25)*18;
        stroke(g,[x,440,end,440-h-r()*17],c,1.4);
      }
    }
  }
  if (snow || line==="alps") {
    for(const x of [31,77,966]) pine(g,r,x,456,100+r()*112,c,snow);
    for(const x of [0,1000]) pine(g,rng(711),x,456,190,c,snow);
  }
  rect(g,0,430,1000,75,c);
  if(mars) {
    ridge(g,r,430,31,c,2);
    for(let i=0;i<50;i++) {
      const x=r()*1000,y=457-r()*39;
      poly(g,[x-18,y,x-11,y-19,x+9,y-27,x+26,y],"#481b2b");
    }
  } else {
    rect(g,0,416,1000,6,c);rect(g,0,416,1000,1.6,"#f9aa845c");
    for(let x=34;x<1000;x+=100) rect(g,x,416,5,24,c);
    if (night) {
      for(let x=0;x<1000;x+=50) {
        stroke(g,[x,437,x+50,391,x+50,437,x,391],c,5);
      }
      rect(g,0,391,1000,8,c);
    }
  }
}
function wires(g,offset,line) {
  const c=line==="mars"?"#452333":"#101a2e", span=1030;
  const start=112-(offset%span);
  for(let i=-1;i<=1;i++) {
    const x=start+i*span;
    if(line!=="mars") {
      for(const [y,sag,width] of [[67,78,2],[77,70,1.1],[100,87,1.3]]) {
        g.beginPath();g.moveTo(x,y);g.quadraticCurveTo(x+span/2,y+sag,x+span,y);
        g.strokeStyle="#10182ed1";g.lineWidth=width;g.stroke();
      }
    }
    if(x<-90 || x>1090) continue;
    if(line==="mars") {
      rect(g,x,317,6,131,c);
      stroke(g,[x-22,343,x,312,x+22,343],c,4);rect(g,x-16,299,33,26,c);
      rect(g,x-10,306,20,12,"#f5b569");glow(g,x,313,28,"#ffb24a9d");
    } else {
      rect(g,x-6,44,12,403,c);rect(g,x+4,50,2,283,"#98697962");
      for(const y of [77,108]) {
        rect(g,x-44,y,90,5,c);
        stroke(g,[x-36,y+4,x,y+38,x+37,y+3],c,2.3);
        for(const dx of [-39,-23,22,39]) {
          rect(g,x+dx,y-9,3,9,c);
          rect(g,x+dx-1.5,y-8,6,3,c);
        }
      }
      rect(g,x-18,151,29,37,c);rect(g,x-10,196,20,5,c);
      stroke(g,[x+3,165,x+32,133,x+75,133],c,3);
      rect(g,x+54,131,21,6,c);
      rect(g,x+57,137,15,3,"#ffe6a1");glow(g,x+64,139,34,"#ffac4cb8");
      for(const y of [253,281,309,337]) rect(g,x-9,y,18,3,c);
      for(let j=0;j<5;j++) rect(g,x-6,351+j*7,12,3.5,"#e9a558");
    }
  }
}
function platform(g,line,t) {
  g.save();
  g.translate(1100*(1-t),0);
  const dark="#172136";
  rect(g,0,372,1100,125,dark);
  rect(g,0,369,1100,11,"#394155");
  rect(g,0,372,1100,3,"#ffc173");
  rect(g,0,0,1100,56,dark);
  for(let x=60;x<=1100;x+=455) {
    rect(g,x,40,15,340,dark);
    stroke(g,[x-69,57,x+7,127,x+76,57],dark,9);
    rect(g,x+102,53,197,7,"#ffebc3");glow(g,x+202,56,106,"#ffdb8b53");
  }
  rect(g,184,315,199,9,dark);
  for(let i=0;i<4;i++)rect(g,188,268+i*11,188,9,"#493542");
  for(let i=0;i<2;i++) rect(g,201+i*161,288,7,88,dark);
  for(const x of [602,860])rect(g,x,218,9,163,dark);
  rect(g,581,177,309,101,dark);
  rect(g,585,181,301,93,"#fff3d3");
  rect(g,585,254,301,14,LINES[line].ink);
  g.fillStyle=dark;g.font="600 34px system-ui";g.textAlign="center";g.fillText(LINES[line].to,736,228);
  g.font="600 12px monospace";g.fillText("N I G H T   L I N E",736,246);
  glow(g,727,178,190,"#ffe3a335");
  g.restore();
}
function makeScene(doc,key,scale) {
  const r=rng(LINES[key].seed);
  const back=layer(doc,scale), mid=layer(doc,scale), near=layer(doc,scale);
  skies(back,r,key);
  if (key==="coast") { coast(back,r); island(mid,r); }
  if (key==="snow" || key==="alps") { alpine(back,r,key==="snow"); village(mid,r,key==="snow"); }
  if (key==="tokyo") { metropolis(back,r); district(mid,r); }
  if (key==="mars") { canyon(back,r); mesas(mid,r); }
  nearField(near,r,key);
  // A fine print texture stays fixed on the glass, not on the moving scenery.
  const noise=layer(doc,1,139,137);
  for(let i=0;i<7800;i++)rect(noise,(r()*139)|0,(r()*137)|0,1,1,r()<.5?"#07051c11":"#fffff911");
  const flakes=Array.from({ length: 134 }, () => [r()*1000,r()*500,.4+r()*2.4]);
  return { key, scale, back:back.canvas, mid:mid.canvas, near:near.canvas, noise:noise.canvas, flakes };
}
function sweep(g,plate,dx) {
  const x=Math.round((dx%1000)*10)/10;
  g.drawImage(plate,-x,0,1000,500);
  if (x>0) g.drawImage(plate,1000-x-.35,0,1000.35,500);
}
function draw(v,time) {
  const canvas=v.el.land, key=v.state.settings.line;
  const w=canvas.clientWidth, h=canvas.clientHeight;
  if (!w || !h) return;
  const scale=clamp(Math.ceil(Math.max(w/1000,h/500)*(v.doc.defaultView.devicePixelRatio || 1)*10)/10,.6,1.6);
  if (v.scene?.key!==key || v.scene.scale!==scale) {
    canvas.width=Math.round(1000*scale);canvas.height=Math.round(500*scale);
    v.scene=makeScene(v.doc,key,scale);
  }
  const scene=v.scene;
  const g=canvas.getContext("2d");
  g.setTransform(scale,0,0,scale,0,0);
  const seconds=time.elapsed/1000, duration=v.state.settings.minutes*60;
  const left=duration-seconds;
  const easedStart=seconds<4 ? seconds*seconds/8 : seconds-2;
  const travel=v.reduced.matches ? 0 : easedStart-Math.pow(Math.max(0,8-left),2)/16;
  const arrival=time.phase==="arrived";
  g.drawImage(scene.back,0,0,1000,500);
  if(key==="coast" || key==="tokyo") {
    for (let i=0;i<47;i++) {
      const seed=scene.flakes[i], x=683+(seed[0]-500)*.11;
      const alpha=Math.max(0,Math.sin(travel*1.8+seed[0]));
      g.globalAlpha=alpha*.9;
      rect(g,x,seed[1]*.13+(key==="tokyo"?347:294),seed[2]*4,1.3,"#ffecc1");
    }
    g.globalAlpha=1;
  }
  sweep(g,scene.mid,travel*10);
  const dusk=Math.sin(time.progress*Math.PI);
  if (dusk>.001) {
    g.globalAlpha=dusk*.45;
    rect(g,0,0,1000,500,gradient(g,0,450,["#071333","#2a2053","#18203e"]));
    g.globalAlpha=1;
  }
  sweep(g,scene.near,travel*92);
  wires(g,travel*140,key);
  if (key==="snow") for(const [x,y,s] of scene.flakes) {
    const px=(x+travel*(4+s*4)+Math.sin(y+travel)*s*2)%1000;
    oval(g,px,(y+travel*(12+s*10))%500,s,s,"#ffffffb8");
  }
  if (!v.reduced.matches && key!=="mars") {
    const interval=duration>1800?360:duration>300?210:115;
    const t=seconds%interval;
    if (t<5 && seconds>=interval && left>10) {
      const x=1000-t*950;
      rect(g,x,0,3750,500,"#111423");
      for(let i=0;i<5;i++){
        const lamp=x+i*769+173;
        rect(g,lamp,148,134,8,"#ffdfae");glow(g,lamp+67,152,124,"#ffb15d47");
        rect(g,lamp-83,317,317,5,"#32333e");
      }
    }
  }
  if (arrival || (!v.reduced.matches && left<8)) platform(g,key,arrival?1:1-(left/8)**2);
  // Reflections of the carriage ceiling in the top of the window.
  poly(g,[363,0,545,0,424,35,230,42],"#ffeacf0c");
  poly(g,[670,0,800,0,716,25,563,29],"#ffeacf0d");
  g.fillStyle=g.createPattern(scene.noise,"repeat");g.fillRect(0,0,1000,500);
  v.painted=true;
}
