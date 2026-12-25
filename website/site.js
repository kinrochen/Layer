"use strict";

const $ = (selector, parent = document) => parent.querySelector(selector);
const $$ = (selector, parent = document) => [...parent.querySelectorAll(selector)];
const icon = (button, name) => $("use", button).setAttribute("href", "#" + name);
const imagePath = key => "assets/" + key + ".webp";

const theme = $(".theme");
const systemTheme = matchMedia("(prefers-color-scheme: dark)");
function setTheme(dark) {
  document.documentElement.dataset.theme = dark ? "dark" : "light";
  icon(theme, dark ? "Sun" : "Moon");
  theme.title = dark ? "切换到浅色外观" : "切换到深色外观";
  theme.setAttribute("aria-label", theme.title);
  $('meta[name="theme-color"]').content = dark ? "#1a2940" : "#d8ebfd";
}
setTheme(systemTheme.matches);
systemTheme.addEventListener("change", event => setTheme(event.matches));
theme.onclick = () => setTheme(document.documentElement.dataset.theme !== "dark");

const header = $(".header");
const menu = $(".menu");
function closeMenu() {
  header.classList.remove("expanded");
  menu.setAttribute("aria-expanded", "false");
  icon(menu, "List");
}
menu.onclick = () => {
  if (header.classList.contains("expanded")) return closeMenu();
  header.classList.add("expanded");
  menu.setAttribute("aria-expanded", "true");
  icon(menu, "X");
};
document.addEventListener("click", event => {
  if (!menu.contains(event.target)) closeMenu();
});
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && header.classList.contains("expanded")) {
    closeMenu();
    menu.focus();
  }
});

new IntersectionObserver(([entry]) => {
  header.classList.toggle("scrolled", !entry.isIntersecting);
}, { threshold: 0.98, rootMargin: "-74px 0px 0px" }).observe($(".intro"));

const navLinks = $$("nav a");
const sections = navLinks.map(link => $(link.hash));
const navObserver = new IntersectionObserver(() => {
  const current = sections.filter(section => section.getBoundingClientRect().top <= innerHeight * .34).pop();
  for (const link of navLinks) {
    if (link.hash === "#" + current?.id) link.setAttribute("aria-current", "location");
    else link.removeAttribute("aria-current");
  }
}, { rootMargin: "-32% 0px -66% 0px" });
sections.forEach(section => navObserver.observe(section));

// Keep the unreleased build offline. All download links share this one setting.
const release = window.layerRelease;
const releaseDialog = $(".release");
$$("[data-version]").forEach(node => node.textContent = "v" + release.version);
for (const link of $$("[data-download]")) {
  if (release.downloadUrl) {
    link.href = release.downloadUrl;
  } else {
    link.setAttribute("aria-haspopup", "dialog");
    link.onclick = event => {
      event.preventDefault();
      releaseDialog.showModal();
    };
  }
}
if (release.downloadUrl) {
  const link = document.createElement("a");
  link.textContent = "下载 Mac 版";
  link.href = release.downloadUrl;
  $(".availability").replaceChildren(link);
}

// A single lightbox for the guided tour, native screenshots and sample photos.
const viewer = $(".viewer");
const frame = $(".viewer-stage img");
const quote = $(".viewer-stage blockquote");
const play = $("#play");
const shots = {
  board: ["工作台", "在同一张工作台上并排放好图片、链接、文字和 PDF。"],
  "v131-space": ["空格预览", "选中图片按空格，左右翻看，再按一次回到原位。"],
  "v135-pair": ["多选托盘", "按 ⇧⌘C 打开多选托盘，点按复制，按住拖出。"],
  folders: ["工作夹", "把项目存为工作夹。下次打开，原来的布局和续记都在。"],
  days: ["按日查看", "同一天的资料和续记可以一起回看。"],
  months: ["月份", "双指捏合，按月份找到之前的工作夹和资料。"],
  years: ["年份", "再缩小一层，浏览每一年的项目。"],
  "v142-coast": ["选择路线", "在工作台的插件菜单安装「夜班列车」，选择一条线路和专注时长。"],
  "v142-ride": ["夜班列车", "列车行驶时可以隐藏倒计时，让窗外的风景陪你专注。"],
  "v142-ticket": ["车票夹", "到站后写一句留言，和这段专注时间一起收进车票夹。"],
  meadow: ["山谷木屋.jpg", "高山草甸与小木屋"],
  coast: ["海岸线", "日落时的灯塔"],
  tide: ["海岸线", "潮汐影展插画"],
  ridge: ["海岸线", "雾岭"],
  note: ["摘录", ""],
};
const steps = $$(".steps details");
const walkthrough = [...steps.map(step => step.dataset.shot), "v142-ride"];
const train = $$("[data-train]").map(button => button.dataset.train);
let gallery = [];
let index = 0;
let timer;

function renderFrame() {
  const key = gallery[index];
  const [title, description] = shots[key];
  $("#viewer-title").textContent = title;
  $(".viewer-caption").textContent = description;
  frame.hidden = key === "note";
  quote.hidden = !frame.hidden;
  if (frame.hidden) quote.innerText = $(".note-content").innerText;
  else {
    frame.src = imagePath(key);
    frame.alt = description;
  }
  $(".viewer-nav span").textContent = (index + 1) + " / " + gallery.length;
}
function autoplay(run) {
  clearInterval(timer);
  timer = null;
  if (run) {
    timer = setInterval(() => {
      if (index === gallery.length - 1) return autoplay(false);
      index++;
      renderFrame();
    }, 4300);
  }
  play.setAttribute("aria-label", run ? "暂停演示" : "播放演示");
  icon(play, run ? "PauseFill" : "PlayFill");
}
function openViewer(list, key = list[0], auto = false) {
  gallery = list;
  index = list.indexOf(key);
  $(".viewer-nav").hidden = list.length < 2;
  play.hidden = !auto;
  renderFrame();
  viewer.showModal();
  autoplay(auto && !matchMedia("(prefers-reduced-motion: reduce)").matches);
}
function changeFrame(offset) {
  autoplay(false);
  index = (index + offset + gallery.length) % gallery.length;
  renderFrame();
}
play.onclick = () => {
  if (!timer && index === gallery.length - 1) changeFrame(1);
  autoplay(!timer);
};
$("#next").onclick = () => changeFrame(1);
$("#previous").onclick = () => changeFrame(-1);
$("#tour").onclick = () => openViewer(walkthrough, "board", true);
$("#release-tour").onclick = () => {
  releaseDialog.close();
  $("#tour").click();
};
viewer.addEventListener("close", () => autoplay(false));
viewer.onkeydown = event => {
  if (event.key === "ArrowRight") changeFrame(1);
  if (event.key === "ArrowLeft") changeFrame(-1);
};
for (const dialog of $$("dialog")) {
  $(".close", dialog).onclick = () => dialog.close();
  dialog.addEventListener("click", event => {
    if (event.target !== dialog) return;
    const rect = dialog.getBoundingClientRect();
    if (event.clientX < rect.left || event.clientX > rect.right ||
        event.clientY < rect.top || event.clientY > rect.bottom) dialog.close();
  });
}

// Drag in the local example only. Leave links and keyboard activation intact.
const canvas = $(".canvas");
const cards = $$(".item");
let drag;
for (const card of cards) {
  let moved = false;
  card.onpointerdown = event => {
    if (!event.isPrimary || event.button !== 0 || drag) return;
    moved = false;
    const rect = card.getBoundingClientRect();
    const bounds = canvas.getBoundingClientRect();
    drag = {
      card, x: event.clientX, y: event.clientY, id: event.pointerId,
      dx: parseFloat(card.style.getPropertyValue("--dx")) || 0,
      dy: parseFloat(card.style.getPropertyValue("--dy")) || 0,
      left: bounds.left - rect.left, right: bounds.right - rect.right,
      top: bounds.top - rect.top, bottom: bounds.bottom - rect.bottom,
    };
    card.setPointerCapture(event.pointerId);
  };
  card.onpointermove = event => {
    if (drag?.card !== card || event.pointerId !== drag.id) return;
    const dx = event.clientX - drag.x;
    const dy = event.clientY - drag.y;
    if (!moved && Math.hypot(dx, dy) < 5) return;
    moved = true;
    card.classList.add("dragging");
    cards.forEach(other => { other.style.zIndex = other === card ? 1 : 0; });
    card.style.setProperty("--dx", drag.dx + Math.min(drag.right, Math.max(drag.left, dx)) + "px");
    card.style.setProperty("--dy", drag.dy + Math.min(drag.bottom, Math.max(drag.top, dy)) + "px");
  };
  card.onlostpointercapture = () => {
    card.classList.remove("dragging");
    drag = null;
  };
  card.onclick = event => {
    if (moved && event.detail) return event.preventDefault();
    const key = card.dataset.preview;
    if (key) openViewer(key === "coast" ? ["coast", "tide", "ridge"] : [key]);
  };
}
function resetCards() {
  cards.forEach(card => card.removeAttribute("style"));
}
window.addEventListener("resize", resetCards);
$("#reset").onclick = () => {
  resetCards();
  $("#board-hint").textContent = "已还原卡片位置";
  setTimeout(() => { $("#board-hint").textContent = "拖动卡片，点击预览"; }, 1400);
};

function choose(button) {
  for (const sibling of button.parentElement.children) {
    sibling.setAttribute("aria-pressed", String(sibling === button));
  }
}
function showShot(img, key) {
  img.src = imagePath(key);
  img.alt = shots[key][1];
  if (!matchMedia("(prefers-reduced-motion: reduce)").matches) {
    img.animate([{opacity:.56}, {opacity:1}], {duration:270});
  }
}
const views = $$("[data-view]").map(button => button.dataset.view);
let activeView = "board";
for (const button of $$("[data-view]")) {
  button.onclick = () => {
    choose(button);
    activeView = button.dataset.view;
    const onBoard = activeView === "board";
    canvas.hidden = $(".workspace-foot").hidden = $("#reset").hidden = !onBoard;
    $(".native-view").hidden = onBoard;
    if (!onBoard) showShot($(".native-view img"), activeView);
  };
}
$("#enlarge").onclick = $(".native-view").onclick = () => openViewer(views, activeView);

let activeStep = "board";
for (const step of steps) {
  step.ontoggle = () => {
    if (!step.open) return;
    for (const other of steps) if (other !== step) other.open = false;
    const img = $(".feature-media img");
    activeStep = step.dataset.shot;
    img.classList.toggle("inset", ["v131-space", "v135-pair"].includes(activeStep));
    showShot(img, activeStep);
  };
}
$(".feature-media").onclick = () => openViewer(walkthrough, activeStep);
let activeTrain = "v142-ride";
for (const button of $$("[data-train]")) {
  button.onclick = () => {
    choose(button);
    activeTrain = button.dataset.train;
    showShot($(".train img"), activeTrain);
  };
}
$(".train").onclick = () => openViewer(train, activeTrain);
