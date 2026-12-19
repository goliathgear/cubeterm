"use strict";

// These are local illustrations. The preview never sends keystrokes to a shell.
const examples = [
  ["front", 0, 0, "studio.local", "cd ~/Projects/cubeterm", "swift build -c release", "Building for production…", "Build complete! (2.48s)"],
  ["right", 0, 90, "web-01.prod", "uptime", "up 8 days, 2 users", "load averages: 0.89 0.96 1.05"],
  ["back", 0, 180, "db-02.internal", "psql -d inventory", "psql (16.2)", "Connected to inventory"],
  ["left", 0, -90, "studio.local", "git status -sb", "## main...origin/main", " M Sources/CubeTerm/Cube.swift"],
  ["top", 90, 0, "devbox", "swift test", "Running tests…", "All tests passed"],
  ["bottom", -90, 0, "backup.local", "ls snapshots", "monday   tuesday   wednesday"]
];
const demo = document.querySelector(".demo");
const stage = document.querySelector("#stage");
const cube = document.querySelector("#cube");
const faces = examples.map(([name, x, y, host, ...lines]) => {
  const face = document.createElement("div");
  face.className = "face";
  const placement = "rotateX(" + x + "deg) rotateY(" + y + "deg) translateZ(28.5cqw)";
  face.style.transform = placement;
  // A slightly smaller solid closes the gaps where three rounded corners meet.
  const core = document.createElement("div");
  core.className = "core";
  core.style.transform = "scale3d(.98,.98,.98) " + placement;
  const screen = document.createElement("div");
  screen.className = "screen";
  const title = document.createElement("strong");
  title.textContent = host;
  screen.append(title);
  for (const line of lines) {
    const marker = document.createElement("b");
    if (line === lines[0] || line.startsWith("swift build")) {
      marker.textContent = "❯ ";
      screen.append(marker);
    }
    if (line.includes("complete!") || line.includes("passed")) {
      marker.textContent = line;
      screen.append(marker);
    } else {
      screen.append(line);
    }
    screen.append("\n");
  }
  screen.append("\n❯ ", document.createElement("i"));
  face.append(screen);
  cube.append(core, face);
  return {face, name, host, screen, basis: new DOMMatrix().rotate(x, y, 0)};
});

function useSkin(name) {
  demo.dataset.skin = name;
  for (const item of faces) {
    const file = name === "obsidian" ? name : name + "-" + item.name;
    item.face.style.backgroundImage = "url(assets/" + file + ".jpg)";
  }
  for (const button of document.querySelectorAll(".skins button")) {
    button.setAttribute("aria-pressed", String(name === button.dataset.name));
  }
}
for (const button of document.querySelectorAll(".skins button")) {
  button.addEventListener("click", () => useSkin(button.dataset.name));
}
useSkin("obsidian");

let pose = new DOMMatrix();
let drag;
function draw(rotation, settled) {
  cube.style.transform = rotation.toString();
  for (const {face, host, screen, basis} of faces) {
    const plane = rotation.multiply(basis);
    const light = Math.max(0, plane.m33);
    face.style.setProperty("--shade", String(.46 * (1 - light)));
    if (settled && light > .99) {
      const angle = Math.round(Math.atan2(plane.m12, plane.m11) * 2 / Math.PI);
      screen.style.transform = "rotate(" + (-angle * 90) + "deg)";
      document.querySelector("#announce").textContent = "Front session: " + host;
    }
  }
}
function rotated(vertical, angle) {
  return new DOMMatrix().rotateAxisAngle(vertical ? 1 : 0, vertical ? 0 : 1, 0, angle).multiply(pose);
}
function turn(vertical, angle) {
  pose = rotated(vertical, angle);
  cube.classList.remove("grabbing");
  draw(pose, true);
}
draw(pose, true);
stage.addEventListener("pointerdown", event => {
  if (drag || event.button !== 0) return;
  stage.setPointerCapture(event.pointerId);
  drag = {id: event.pointerId, x: event.clientX, y: event.clientY, angle: 0};
});
stage.addEventListener("pointermove", event => {
  if (event.pointerId !== drag?.id) return;
  const dx = event.clientX - drag.x, dy = event.clientY - drag.y;
  if (drag.vertical === undefined && Math.hypot(dx, dy) < 5) return;
  drag.vertical ??= Math.abs(dy) > Math.abs(dx);
  drag.angle = Math.max(-180, Math.min(180, (drag.vertical ? -dy : dx) * 270 / stage.clientWidth));
  cube.classList.add("grabbing");
  draw(rotated(drag.vertical, drag.angle), false);
});
function endDrag(event) {
  if (event.pointerId !== drag?.id) return;
  const {vertical, angle} = drag;
  drag = null;
  if (event.type !== "pointerup") return turn(false, 0);
  if (vertical === undefined) return turn(false, -90);
  const steps = Math.abs(angle) > 130 ? 2 : Math.abs(angle) > 16 ? 1 : 0;
  turn(vertical, Math.sign(angle) * steps * 90);
}
for (const type of ["pointerup", "pointercancel", "lostpointercapture"]) stage.addEventListener(type, endDrag);
stage.addEventListener("keydown", event => {
  if (drag) return;
  const direction = {ArrowLeft: [false,90], ArrowRight: [false,-90], ArrowUp: [true,-90], ArrowDown: [true,90]}[event.key];
  if (direction) { event.preventDefault(); turn(...direction); }
});

// Keep the fallback release link usable if a visitor blocks scripts or the feed is unavailable.
async function latestRelease() {
  const response = await fetch("appcast.xml", {cache: "no-cache"});
  if (!response.ok) return;
  const xml = new DOMParser().parseFromString(await response.text(), "application/xml");
  const item = xml.querySelector("channel > item");
  const version = item?.querySelector("title")?.textContent;
  if (!/^\d+\.\d+\.\d+$/.test(version)) return;
  const release = "https://github.com/goliathgear/cubeterm/releases/";
  const url = release + "download/v" + version + "/CubeTerm-" + version + "-macOS-Apple-Silicon.dmg";
  if (item.querySelector("enclosure")?.getAttribute("url") !== url) return;
  document.querySelector("#download").href = url;
  const link = document.querySelector(".version");
  link.textContent = "v" + version;
  link.href = release + "tag/v" + version;

  // Keep the gesture guide in sync with the download while the new controls are in preview.
  const [major, minor, patch] = version.split(".").map(Number);
  if (major > 0 || minor > 4 || (minor === 4 && patch > 1)) {
    document.querySelector("#drag-action").textContent = "Select and copy";
    document.querySelector("#shift-drag-action").textContent = "Turn the cube";
  }
}
latestRelease().catch(() => {});

const copyFeed = document.querySelector("#copy-feed");
const feedURL = document.querySelector("#feed-url");
const copyStatus = document.querySelector("#copy-status");
let clearStatus;
copyFeed.addEventListener("click", async () => {
  clearTimeout(clearStatus);
  try {
    await navigator.clipboard.writeText(feedURL.textContent);
    feedURL.hidden = true;
    copyStatus.textContent = "Update URL copied.";
    clearStatus = setTimeout(() => { copyStatus.textContent = ""; }, 3000);
  } catch {
    feedURL.hidden = false;
    copyStatus.textContent = "Copy the address below manually.";
    window.getSelection()?.selectAllChildren(feedURL);
  }
});
feedURL.hidden = true;
copyFeed.hidden = false;
