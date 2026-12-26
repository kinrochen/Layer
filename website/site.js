const { version, downloadUrl, notarized } = window.layerRelease || {};
if (version) document.querySelector("[data-version]").textContent = "v" + version;
if (downloadUrl?.endsWith("/Layer-macOS.dmg")) {
  const action = document.querySelector("[data-action]");
  action.href = downloadUrl;
  action.querySelector("span").textContent = "下载 Mac 版";
  const installer = document.querySelector("[data-install]");
  installer.href = action.href;
  installer.hidden = false;
  document.querySelector("[data-build]").hidden = true;
  const signing = notarized
    ? "已通过 Apple 公证。"
    : "本版使用临时签名，未经 Apple 公证，macOS 可能会阻止打开。";
  document.querySelector("[data-status]").textContent = "打开 DMG，将 Layer 拖入「应用程序」。" + signing;
  document.querySelector("[data-release]").hidden = false;
}

// Show the full sequence when no script runs. With JS, an expanded item
// shares the image area on desktop and keeps its screenshot inline on mobile.
const space = document.querySelector(".space");
const controls = Array.from(space.querySelectorAll("button"));
function expandFeature(selected) {
  for (const control of controls) {
    const open = control === selected;
    control.setAttribute("aria-expanded", String(open));
    control.setAttribute("aria-disabled", String(open));
    document.getElementById(control.getAttribute("aria-controls")).hidden = !open;
  }
}
controls.forEach((control, index) => {
  control.addEventListener("click", () => {
    if (control.getAttribute("aria-expanded") === "true") return;
    expandFeature(control);
    const item = control.closest("article");
    if (matchMedia("(max-width: 760px)").matches) {
      item.scrollIntoView({ block: "start" });
    } else {
      space.scrollIntoView({ block: "nearest" });
    }
  });
  control.addEventListener("keydown", event => {
    const target = {
      ArrowUp: (index + controls.length - 1) % controls.length,
      ArrowDown: (index + 1) % controls.length,
      Home: 0, End: controls.length - 1,
    }[event.key];
    if (target === undefined) return;
    event.preventDefault();
    controls[target].focus();
  });
});
expandFeature(controls[0]);
space.classList.add("enhanced");

// Follow page position without altering the URL or taking over scrolling.
const anchors = Array.from(document.querySelectorAll("nav a[href^='#']"));
const sections = anchors.map(a => document.querySelector(a.hash));
const header = document.querySelector("header");
function updateLocation() {
  const atEnd = scrollY + innerHeight >= document.documentElement.scrollHeight - 2;
  const marker = Math.max(105, Math.min(innerHeight * .36, 320));
  const reached = sections.findLastIndex(section => section.getBoundingClientRect().top < marker);
  const active = atEnd ? anchors.at(-1) : anchors[Math.max(0, reached)];
  header.classList.toggle("scrolled", scrollY > 24);
  if (active.hasAttribute("aria-current")) return;
  for (const a of anchors) a.removeAttribute("aria-current");
  active.setAttribute("aria-current", "location");
}
updateLocation();
window.addEventListener("scroll", updateLocation, { passive: true });
window.addEventListener("resize", updateLocation);

// Only mount the bundled plugin while the visitor is trying it. No account or saved state.
const train = document.querySelector("#train");
if (train.showModal) {
  const start = document.querySelector(".try-train");
  const frame = train.querySelector("iframe");
  start.hidden = false;
  start.addEventListener("click", () => {
    frame.src = "assets/night-train.html";
    train.showModal();
  });
  train.querySelector("button").addEventListener("click", () => train.close());
  // Esc inside the sandbox does not bubble to the surrounding dialog.
  window.addEventListener("message", event => {
    if (train.open && event.source === frame.contentWindow && event.data === "layer:close-night-train") {
      train.close();
    }
  });
  train.addEventListener("click", event => {
    if (event.target === train) train.close();
  });
  train.addEventListener("close", () => {
    frame.removeAttribute("src");
    start.focus({ preventScroll: true });
  });
}

// Keep the movie off the initial page load. The normal link also works without JavaScript.
const film = document.querySelector("#film");
const watch = document.querySelector(".watch");
const video = film.querySelector("video");
if (film.showModal && video.canPlayType("video/mp4")) {
  const errorMessage = film.querySelector(".film-error");
  const wideSource = watch.getAttribute("href");
  function playFilm(source) {
    film.classList.toggle("portrait", source === watch.dataset.portrait);
    errorMessage.hidden = true;
    video.hidden = false;
    if (video.error || video.getAttribute("src") !== source) video.src = source;
    video.play().catch(() => { /* Keep native controls for browsers that require another gesture. */ });
  }
  video.addEventListener("error", () => {
    if (!film.open) return;
    if (video.getAttribute("src") === watch.dataset.portrait) {
      playFilm(wideSource);
    } else {
      video.hidden = true;
      errorMessage.hidden = false;
    }
  });
  watch.setAttribute("aria-haspopup", "dialog");
  watch.addEventListener("click", event => {
    if (event.metaKey || event.shiftKey || event.ctrlKey || event.altKey) return;
    event.preventDefault();
    const tall = matchMedia("(max-width: 760px) and (orientation: portrait)").matches;
    film.showModal();
    playFilm(tall ? watch.dataset.portrait : wideSource);
  });
  film.querySelector("button").addEventListener("click", () => film.close());
  film.addEventListener("click", event => {
    if (event.target === film) film.close();
  });
  film.addEventListener("close", () => {
    video.pause();
    video.currentTime = 0;
    watch.focus({ preventScroll: true });
  });
}

const viewer = document.querySelector("#viewer");
if (viewer.showModal) {
  const image = viewer.querySelector("img");
  for (const still of document.querySelectorAll(".still")) {
    still.addEventListener("click", event => {
      if (event.metaKey || event.shiftKey || event.ctrlKey || event.altKey) return;
      event.preventDefault();
      image.src = still.href;
      image.alt = still.querySelector("img").alt;
      viewer.showModal();
    });
  }
  viewer.addEventListener("click", () => viewer.close());
}

(function setupShelf() {
  const shelf = document.querySelector(".collection");
  const toggle = shelf.querySelector(".shelf-toggle");
  const reset = shelf.querySelector(".shelf-reset");
  toggle.hidden = false;
  shelf.querySelector("figcaption").hidden = false;
  const tip = shelf.querySelector(".shelf-tip");
  const help = tip.textContent;
  const cards = [...shelf.querySelectorAll(":scope > .glass")];
  const stack = cards.slice();
  const positions = new Map();
  const arrows = { ArrowLeft: [-6, 0], ArrowRight: [6, 0], ArrowUp: [0, -6], ArrowDown: [0, 6] };

  function raise(card) {
    if (stack.at(-1) === card) return;
    stack.splice(stack.indexOf(card), 1);
    stack.push(card);
    stack.forEach((item, i) => { item.style.zIndex = i + 1; });
    reset.hidden = false;
  }
  // Store offsets relative to the shelf so a resize preserves the arrangement.
  function place(card, dx = 0, dy = 0) {
    const w = shelf.clientWidth, h = shelf.clientHeight;
    if (!w || !h) return;
    const [x, y] = positions.get(card) || [0, 0];
    const right = toggle.offsetLeft - card.offsetWidth - w * .025;
    const left = Math.max(0, Math.min(right, card.offsetLeft + x * w + dx));
    const top = Math.max(0, Math.min(h - card.offsetHeight, card.offsetTop + y * h + dy));
    const tx = left - card.offsetLeft, ty = top - card.offsetTop;
    card.style.translate = `${tx}px ${ty}px`;
    positions.set(card, [tx / w, ty / h]);
    reset.hidden = card.inert;
  }
  new ResizeObserver(() => positions.forEach((_, card) => place(card))).observe(shelf);

  for (const card of cards) {
    card.tabIndex = 0;
    card.setAttribute("role", "button");
    card.setAttribute("aria-description", "点按置顶，方向键移动");
    card.addEventListener("click", () => raise(card));
    card.addEventListener("keydown", event => {
      const delta = arrows[event.key];
      if (!delta && event.key !== " " && event.key !== "Enter") return;
      event.preventDefault();
      raise(card);
      if (delta) place(card, ...delta);
    });
    let x, y;
    card.addEventListener("pointerdown", event => {
      if (!event.isPrimary || event.button !== 0) return;
      x = event.clientX;
      y = event.clientY;
      card.setPointerCapture(event.pointerId);
    });
    card.addEventListener("pointermove", event => {
      if (!event.isPrimary || !card.hasPointerCapture(event.pointerId) || card.inert) return;
      const dx = event.clientX - x, dy = event.clientY - y;
      if (!card.classList.contains("dragging")) {
        if (Math.hypot(dx, dy) < 4) return;
        if (event.pointerType === "touch" && Math.abs(dy) > Math.abs(dx)) {
          card.releasePointerCapture(event.pointerId);
          return;
        }
      }
      card.classList.add("dragging");
      raise(card);
      place(card, dx, dy);
      x = event.clientX;
      y = event.clientY;
    });
    card.addEventListener("lostpointercapture", () => card.classList.remove("dragging"));
  }
  toggle.addEventListener("click", () => {
    const closed = shelf.classList.toggle("is-closed");
    toggle.setAttribute("aria-expanded", String(!closed));
    toggle.setAttribute("aria-label", closed ? "展开桌上的物品" : "收起桌上的物品");
    tip.textContent = closed ? "点右侧把手，展开边桌" : help;
    for (const card of cards) card.inert = closed;
    reset.hidden = closed || (!positions.size && cards.every((card, i) => card === stack[i]));
  });
  reset.addEventListener("click", () => {
    positions.clear();
    cards.forEach((card, i) => {
      stack[i] = card;
      card.style.translate = "";
      card.style.zIndex = "";
    });
    reset.hidden = true;
    toggle.focus({ preventScroll: true });
  });
})();
