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

const viewer = document.querySelector("dialog");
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
