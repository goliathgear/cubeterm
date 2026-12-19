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

// A single sheet of six square photos. Inset each tile slightly to avoid seams.
const landscapes = examples.map((_, index) => {
  const x = [0.3, 50, 99.7][index % 3];
  const y = index < 3 ? 0.6 : 99.4;
  return `url("assets/photo-cube.jpg") ${x}% ${y}% / 304% 203% no-repeat`;
});

function createCube(demo, onFront = () => {}) {
  const stage = demo.querySelector(".stage");
  const cube = stage.querySelector(".cube");
  // Project each plane directly. WebKit can flatten nested preserve-3d layers.
  const camera = new DOMMatrix().rotate(-15, 0, 0).rotate(0, -28, 0);
  const depth = 240, radius = 28.5; // In hundredths of the preview width.
  const faces = examples.map(([, x, y, host, ...lines]) => {
    const face = document.createElement("div");
    face.className = "face";
    const placement = `rotateX(${x}deg) rotateY(${y}deg) translateZ(${radius}cqw)`;
    face.style.transform = "var(--view) " + placement;
    // A slightly smaller solid closes the gaps where three rounded corners meet.
    const core = document.createElement("div");
    core.className = "core";
    core.style.transform = "var(--view) scale3d(.98,.98,.98) " + placement;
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
    const texture = document.createElement("div");
    texture.className = "texture";
    face.append(texture, screen);
    cube.append(core, face);
    return {face, core, texture, host, basis: new DOMMatrix().rotate(x, y, 0)};
  });

  let pose = new DOMMatrix();
  let drag, animation;
  function draw(rotation, settled) {
    const view = camera.multiply(rotation);
    cube.style.setProperty("--view", `perspective(${depth}cqw) ${view}`);
    for (const [index, {face, core, host, basis}] of faces.entries()) {
      face.hidden = core.hidden = view.multiply(basis).m33 <= radius / depth;
      const plane = rotation.multiply(basis);
      const light = Math.max(0, plane.m33);
      face.style.setProperty("--shade", String(.46 * (1 - light)));
      if (!settled) continue;
      face.classList.toggle("front", light > .99);
      if (light > .99) {
        const angle = Math.round(Math.atan2(plane.m12, plane.m11) * 2 / Math.PI);
        face.style.setProperty("--upright", "rotate(" + (-angle * 90) + "deg)");
        stage.querySelector("[role=status]").textContent = examples[index][0] + " face, " + host;
        onFront(index);
      }
    }
  }
  function rotated(vertical, angle) {
    return new DOMMatrix().rotateAxisAngle(vertical ? 1 : 0, vertical ? 0 : 1, 0, angle).multiply(pose);
  }
  function turn(vertical, angle, from = 0) {
    cancelAnimationFrame(animation);
    pose = rotated(vertical, angle);
    draw(pose, true);
    if (angle === from || matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const start = performance.now();
    function step() {
      const remaining = Math.max(0, 1 - (performance.now() - start) / 420);
      draw(rotated(vertical, (from - angle) * remaining ** 3), false);
      if (remaining) animation = requestAnimationFrame(step);
    }
    step();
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
    cancelAnimationFrame(animation);
    draw(rotated(drag.vertical, drag.angle), false);
  });
  function endDrag(event) {
    if (event.pointerId !== drag?.id) return;
    const {vertical, angle} = drag;
    drag = null;
    if (event.type !== "pointerup") return turn(vertical, 0, angle);
    if (vertical === undefined) return turn(false, -90);
    const steps = Math.abs(angle) > 130 ? 2 : Math.abs(angle) > 16 ? 1 : 0;
    turn(vertical, Math.sign(angle) * steps * 90, angle);
  }
  for (const type of ["pointerup", "pointercancel", "lostpointercapture"]) stage.addEventListener(type, endDrag);
  stage.addEventListener("keydown", event => {
    if (drag) return;
    const direction = {ArrowLeft: [false,90], ArrowRight: [false,-90], ArrowUp: [true,-90], ArrowDown: [true,90]}[event.key];
    if (direction) { event.preventDefault(); turn(...direction); }
  });

  return {
    paint(images) {
      faces.forEach(({texture}, index) => { texture.style.background = images[index]; });
    },
    showFace(index) {
      if (drag || faces[index].face.classList.contains("front")) return;
      const normal = pose.multiply(faces[index].basis);
      turn(Math.abs(normal.m32) > .5, normal.m33 < -.5 ? 180 : 90 * Math.round(normal.m32 - normal.m31));
    }
  };
}

const demo = document.querySelector(".hero .demo");
const preview = createCube(demo);
let photoFaces = landscapes.slice();
const skins = demo.querySelectorAll(".skins button");
function useSkin(name) {
  demo.dataset.skin = name;
  preview.paint(name === "photo" ? photoFaces : examples.map(([face]) => {
    const file = name === "obsidian" ? name : name + "-" + face;
    return `url("assets/${file}.jpg") center / cover`;
  }));
  for (const button of skins) {
    button.setAttribute("aria-pressed", String(name === button.dataset.name));
  }
}
for (const button of skins) {
  button.addEventListener("click", () => useSkin(button.dataset.name));
}
useSkin("obsidian");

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
