// The accent colour field: saturation across, brightness down, and a hue strip below it —
// the same picker as the client's ColorField (client/lib/shared/widgets/color_field.dart),
// so both front ends offer the same gesture instead of three RGB sliders. The tone the
// field emits is previewed live on the page and saved when the pointer is up (user story 78).

import { resolvedTheme } from "./ui.js";

const PAPER = { light: "#FAF9F5", dark: "#262624" };

function clamp01(value) {
  return Math.min(1, Math.max(0, value));
}

export function colorFieldHTML() {
  return `
    <div class="colorfield">
      <div class="colorfield-area" data-cf-area role="slider" tabindex="0"
           aria-label="Sättigung und Helligkeit" aria-valuemin="0" aria-valuemax="100">
        <span class="colorfield-thumb" data-cf-area-thumb></span>
      </div>
      <div class="colorfield-hue" data-cf-hue role="slider" tabindex="0"
           aria-label="Farbton" aria-valuemin="0" aria-valuemax="360">
        <span class="colorfield-thumb" data-cf-hue-thumb></span>
      </div>
    </div>`;
}

// Wires one field into `root` (the element that holds the field markup, the hex label
// `[data-cf-hex]` and the hint `[data-cf-hint]`). onCommit runs when the draft is saved.
export function mountColorField(root, { onCommit } = {}) {
  const area = root.querySelector("[data-cf-area]");
  const hue = root.querySelector("[data-cf-hue]");
  if (!area || !hue) return;
  const A = window.SaphireAccent;
  const areaThumb = area.querySelector("[data-cf-area-thumb]");
  const hueThumb = hue.querySelector("[data-cf-hue-thumb]");
  const hexLabel = root.querySelector("[data-cf-hex]");
  const hint = root.querySelector("[data-cf-hint]");

  // HSV is kept here instead of being re-derived from the emitted RGB: black and grey
  // collapse the hue, and the pointer must find it again on the way back up.
  let hsv = A.rgbToHsv(A.hexToRgb(A.read() || A.HOUSE_ACCENT));

  const currentHex = () => A.rgbToHex(A.hsvToRgb(hsv.h, hsv.s, hsv.v));

  function paint() {
    const hex = currentHex();
    // Saturation across, brightness down, on the pure hue of the moment.
    area.style.background =
      "linear-gradient(to top, #000, transparent), " +
      "linear-gradient(to right, #fff, transparent), " +
      "hsl(" + Math.round(hsv.h) + ", 100%, 50%)";
    areaThumb.style.left = hsv.s * 100 + "%";
    areaThumb.style.top = (1 - hsv.v) * 100 + "%";
    areaThumb.style.background = hex;
    hueThumb.style.left = (hsv.h / 360) * 100 + "%";
    if (hexLabel) hexLabel.textContent = hex;
    area.setAttribute("aria-valuenow", String(Math.round(hsv.s * 100)));
    area.setAttribute(
      "aria-valuetext",
      "Sättigung " + Math.round(hsv.s * 100) + " %, Helligkeit " + Math.round(hsv.v * 100) + " %",
    );
    hue.setAttribute("aria-valuenow", String(Math.round(hsv.h)));
    hue.setAttribute("aria-valuetext", Math.round(hsv.h) + " Grad");
    // The whole page takes the tone while the pointer is down.
    A.apply(resolvedTheme(), hex);
    // The hint appears when the pick has less than 3:1 on the paper, the client's rule
    // (settings_screen.dart): the derived tones then carry the readability instead.
    if (hint) {
      const paper = A.hexToRgb(PAPER[resolvedTheme()] || PAPER.light);
      hint.hidden = !(
        A.normalize(hex) !== A.HOUSE_ACCENT &&
        A.contrastRatio(A.hexToRgb(hex), paper) < 3
      );
    }
  }

  function commit() {
    const hex = A.normalize(currentHex());
    A.write(hex === A.HOUSE_ACCENT ? null : hex);
    if (onCommit) onCommit(hex);
  }

  function pickFrom(el, event, apply) {
    const rect = el.getBoundingClientRect();
    apply((event.clientX - rect.left) / rect.width, (event.clientY - rect.top) / rect.height);
    paint();
  }

  function drag(el, apply) {
    el.addEventListener("pointerdown", (event) => {
      el.focus();
      const move = (ev) => pickFrom(el, ev, apply);
      const end = () => {
        window.removeEventListener("pointermove", move);
        window.removeEventListener("pointerup", end);
        window.removeEventListener("pointercancel", end);
        commit();
      };
      // The listeners live on the window, not on the field: the hint can change the
      // dialog's height while the pointer is down, and an element-level pointerup would
      // then land outside the field and the draft would never be saved.
      window.addEventListener("pointermove", move);
      window.addEventListener("pointerup", end);
      window.addEventListener("pointercancel", end);
      move(event);
    });
  }

  drag(area, (x, y) => {
    hsv = { h: hsv.h, s: clamp01(x), v: 1 - clamp01(y) };
  });
  drag(hue, (x) => {
    hsv = { h: clamp01(x) * 360, s: hsv.s, v: hsv.v };
  });

  // The pointer moves brightness; the arrows give a keyboard the same control, five
  // percent per press (the client's semantics steps are 0.05 as well). The hue strip is
  // horizontal, so only left and right answer there.
  area.addEventListener("keydown", (event) => {
    const step = 0.05;
    if (event.key === "ArrowLeft") hsv = { h: hsv.h, s: clamp01(hsv.s - step), v: hsv.v };
    else if (event.key === "ArrowRight") hsv = { h: hsv.h, s: clamp01(hsv.s + step), v: hsv.v };
    else if (event.key === "ArrowUp") hsv = { h: hsv.h, s: hsv.s, v: clamp01(hsv.v + step) };
    else if (event.key === "ArrowDown") hsv = { h: hsv.h, s: hsv.s, v: clamp01(hsv.v - step) };
    else return;
    event.preventDefault();
    paint();
    commit();
  });
  hue.addEventListener("keydown", (event) => {
    const step = 10;
    if (event.key === "ArrowLeft") hsv = { h: (hsv.h - step + 360) % 360, s: hsv.s, v: hsv.v };
    else if (event.key === "ArrowRight") hsv = { h: (hsv.h + step) % 360, s: hsv.s, v: hsv.v };
    else return;
    event.preventDefault();
    paint();
    commit();
  });

  paint();
}