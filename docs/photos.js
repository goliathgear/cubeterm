"use strict";

// This demo runs in memory. Only the cropped pixels make it onto a face.
const picker = document.querySelector("#photo-file");
const choose = document.querySelector("#choose-photo");
const applyAll = document.querySelector("#apply-all");
const photoStatus = document.querySelector("#photo-status");
let selected = 0;
let previous;

const thumbnails = examples.map(([name], index) => {
  const button = document.createElement("button");
  button.type = "button";
  button.append(document.createElement("span"), name);
  button.addEventListener("click", () => photoCube.showFace(index));
  document.querySelector("#faces").append(button);
  return button;
});

const photoCube = createCube(document.querySelector("#photo-cube .demo"), index => {
  selected = index;
  thumbnails.forEach((button, i) => button.setAttribute("aria-pressed", String(index === i)));
  choose.setAttribute("aria-label", "Choose photo for the " + examples[index][0] + " face");
});

function paintPhotos(message = "") {
  photoCube.paint(photoFaces);
  if (demo.dataset.skin === "photo") preview.paint(photoFaces);
  thumbnails.forEach((button, i) => { button.firstChild.style.background = photoFaces[i]; });
  applyAll.textContent = previous ? "Undo Apply to All" : "Apply to All Faces";
  photoStatus.textContent = message;
}
paintPhotos();

applyAll.addEventListener("click", () => {
  if (previous) {
    photoFaces = previous;
    previous = null;
    paintPhotos("Previous photos restored.");
  } else {
    previous = photoFaces;
    photoFaces = Array(examples.length).fill(photoFaces[selected]);
    paintPhotos("All six faces now use the same photo.");
  }
});
document.querySelector("#reset-photos").addEventListener("click", () => {
  photoFaces = landscapes.slice();
  previous = null;
  photoCube.showFace(0);
  paintPhotos("Sample photos restored.");
});

const crop = document.querySelector("#crop");
const canvas = crop.querySelector("canvas");
const context = canvas.getContext("2d");
const zoom = document.querySelector("#zoom");
let image, target, pointer;
let centerX, centerY, side;

function drawCrop() {
  side = Math.min(image.naturalWidth, image.naturalHeight) * 100 / zoom.value;
  centerX = Math.max(side / 2, Math.min(image.naturalWidth - side / 2, centerX));
  centerY = Math.max(side / 2, Math.min(image.naturalHeight - side / 2, centerY));
  context.fillStyle = "#080b0c";
  context.fillRect(0, 0, canvas.width, canvas.height);
  context.drawImage(image, centerX - side / 2, centerY - side / 2, side, side, 0, 0, canvas.width, canvas.height);
  crop.querySelector("output").value = zoom.value + "%";
}

choose.addEventListener("click", () => picker.click());
picker.addEventListener("change", async () => {
  const file = picker.files[0];
  if (!file) return;
  picker.value = "";
  target = selected;
  choose.disabled = true;
  const url = URL.createObjectURL(file);
  try {
    image = new Image();
    image.src = url;
    await image.decode();
    centerX = image.naturalWidth / 2;
    centerY = image.naturalHeight / 2;
    zoom.value = 100;
    drawCrop();
    document.querySelector("#crop-title").textContent = "Crop for the " + examples[target][0] + " face";
    crop.returnValue = "";
    crop.showModal();
  } catch {
    image = null;
    photoStatus.textContent = "This browser couldn’t open that photo. Try a JPEG, PNG, or WebP file.";
  } finally {
    URL.revokeObjectURL(url);
    choose.disabled = false;
  }
});

zoom.addEventListener("input", drawCrop);
canvas.addEventListener("pointerdown", event => {
  if (pointer || event.button !== 0) return;
  canvas.setPointerCapture(event.pointerId);
  pointer = event;
});
canvas.addEventListener("pointermove", event => {
  if (event.pointerId !== pointer?.pointerId) return;
  centerX -= (event.clientX - pointer.clientX) * side / canvas.clientWidth;
  centerY -= (event.clientY - pointer.clientY) * side / canvas.clientHeight;
  pointer = event;
  drawCrop();
});
canvas.addEventListener("lostpointercapture", () => { pointer = null; });
canvas.addEventListener("keydown", event => {
  const step = side * (event.shiftKey ? .1 : .01);
  switch (event.key) {
    case "ArrowLeft": centerX += step; break;
    case "ArrowRight": centerX -= step; break;
    case "ArrowUp": centerY += step; break;
    case "ArrowDown": centerY -= step; break;
    default: return;
  }
  event.preventDefault();
  drawCrop();
});

document.querySelector("#cancel-crop").addEventListener("click", () => crop.close("cancel"));
crop.addEventListener("close", () => {
  if (crop.returnValue === "apply") {
    photoFaces[target] = 'url("' + canvas.toDataURL("image/jpeg", .9) + '") center / cover';
    previous = null;
    photoCube.showFace(target);
    paintPhotos("Photo applied to the " + examples[target][0] + " face.");
  }
  image = pointer = null;
  context.clearRect(0, 0, canvas.width, canvas.height);
  choose.focus({preventScroll: true});
});
