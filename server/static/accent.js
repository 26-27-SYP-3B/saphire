// The accent colour settings of the web front end. A plain script, not an ES module: the
// pre-paint script in index.html runs before the first paint and needs the derivation
// right away, so this file exposes itself as window.SaphireAccent instead of importing.
//
// The derivation mirrors client/lib/app/theme.dart (DreamTokens.withAccent): the house
// terracotta keeps the hand-tuned palette in style.css, any other accent gets tones derived
// from it — a button fill that stands 3:1 off the paper and carries a 4.5:1 label, and an
// action ink that clears 4.5:1 on every surface it can sit on. AGENTS.md: a UI change
// belongs to both front ends; when the client's tokens change, this file must follow.

(function () {
  "use strict";

  const HOUSE_ACCENT = "#D97757";
  const WHITE = "#FFFFFF";
  const INK = "#1F1E1D";
  const CREAM = "#FAF9F5";
  const ACCENT_KEY = "saphire.accent";

  // The surfaces a tone has to be readable on, per brightness — the web equivalents of the
  // client's bg/bgSubtle/bgRaised/bgHover/surface (DreamTokens in client/lib/app/theme.dart).
  const SURFACES = {
    light: ["#FAF9F5", "#F5F4EE", "#F0EEE6", "#EFEDE4", "#FFFFFF"],
    dark: ["#262624", "#1F1E1D", "#30302E", "#2E2E2B", "#30302E"],
  };

  /* ---------- colour maths ---------- */

  function clamp(value, lo, hi) {
    return Math.min(hi, Math.max(lo, value));
  }

  // "#rgb"/"#rrggbb" to 0..255 channels; anything else is null, so a broken localStorage
  // entry behaves like no accent at all instead of painting the page with garbage.
  function hexToRgb(hex) {
    let value = String(hex || "").trim();
    if (value.startsWith("#")) value = value.slice(1);
    if (value.length === 3) value = value.split("").map((ch) => ch + ch).join("");
    if (!/^[0-9a-f]{6}$/i.test(value)) return null;
    return [
      parseInt(value.slice(0, 2), 16),
      parseInt(value.slice(2, 4), 16),
      parseInt(value.slice(4, 6), 16),
    ];
  }

  function rgbToHex(rgb) {
    return "#" + rgb
      .map((v) => clamp(Math.round(v), 0, 255).toString(16).padStart(2, "0"))
      .join("")
      .toUpperCase();
  }

  function normalize(hex) {
    const rgb = hexToRgb(hex);
    return rgb === null ? null : rgbToHex(rgb);
  }

  // Dart's Color.lerp: per channel linear in 0..1 (client/lib/app/theme.dart).
  function lerpRgb(from, to, t) {
    return from.map((v, i) => v + (to[i] - v) * t);
  }

  // HSV with the same shape as Flutter's HSVColor: the field keeps hue and saturation even
  // when the colour is black or grey, because those collapse the hue in RGB alone.
  function hsvToRgb(h, s, v) {
    h = ((h % 360) + 360) % 360;
    s = clamp(s, 0, 1);
    v = clamp(v, 0, 1);
    const c = v * s;
    const x = c * (1 - Math.abs(((h / 60) % 2) - 1));
    const m = v - c;
    let rgb;
    if (h < 60) rgb = [c, x, 0];
    else if (h < 120) rgb = [x, c, 0];
    else if (h < 180) rgb = [0, c, x];
    else if (h < 240) rgb = [0, x, c];
    else if (h < 300) rgb = [x, 0, c];
    else rgb = [c, 0, x];
    return rgb.map((channel) => clamp(Math.round((channel + m) * 255), 0, 255));
  }

  function rgbToHsv(rgb) {
    const [r, g, b] = rgb.map((v) => v / 255);
    const max = Math.max(r, g, b);
    const min = Math.min(r, g, b);
    const d = max - min;
    let h = 0;
    if (d !== 0) {
      if (max === r) h = ((g - b) / d) % 6;
      else if (max === g) h = (b - r) / d + 2;
      else h = (r - g) / d + 4;
      h *= 60;
      if (h < 0) h += 360;
    }
    return { h: h, s: max === 0 ? 0 : d / max, v: max };
  }

  // The WCAG relative luminance and contrast ratio, the same formulas as
  // _luminance/contrastRatio in client/lib/app/theme.dart.
  function luminance(rgb) {
    const channel = (value) => {
      const v = value / 255;
      return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
    };
    return 0.2126 * channel(rgb[0]) + 0.7152 * channel(rgb[1]) + 0.0722 * channel(rgb[2]);
  }

  function contrastRatio(a, b) {
    const first = luminance(a);
    const second = luminance(b);
    const lighter = Math.max(first, second);
    const darker = Math.min(first, second);
    return (lighter + 0.05) / (darker + 0.05);
  }

  /* ---------- the derivation (DreamTokens.withAccent) ---------- */

  // _readable in theme.dart: move towards black — or white, when the surfaces are so dark
  // that only white can carry text — until the tone clears min against every surface.
  function readable(rgb, surfaces, min) {
    const fits = (candidate) =>
      surfaces.every((surface) => contrastRatio(candidate, hexToRgb(surface)) >= min);
    const towards = surfaces.every((surface) => contrastRatio([0, 0, 0], hexToRgb(surface)) >= min)
      ? [0, 0, 0]
      : [255, 255, 255];
    let result = rgb;
    for (let i = 0; i < 32 && !fits(result); i++) result = lerpRgb(result, towards, 0.1);
    return result;
  }

  // _buttonFill in theme.dart: a filled button has to stand out from the page (3:1) and
  // carry a label (4.5:1, white or ink). For some picks no tone near the accent clears
  // both, so the search walks outwards from the accent and takes the first tone that does.
  function buttonFill(accent, bg) {
    const white = [255, 255, 255];
    const ink = hexToRgb(INK);
    const fits = (candidate) =>
      contrastRatio(candidate, bg) >= 3 &&
      (contrastRatio(white, candidate) >= 4.5 || contrastRatio(ink, candidate) >= 4.5);
    let result = accent;
    for (let step = 1; step <= 32 && !fits(result); step++) {
      for (const towards of [[0, 0, 0], white]) {
        result = lerpRgb(accent, towards, Math.min(step * 0.1, 1));
        if (fits(result)) return result;
      }
    }
    return result;
  }

  // The CSS variables for an accent in a brightness — or null for the house terracotta,
  // where the hand-tuned palette in style.css stands unchanged and the look stays
  // pixel-identical to the asset. --logo-glyph is null when the cream S clears the tile
  // (3:1, saphire_logo.dart), because the inline SVG falls back to cream on its own.
  function derive(theme, accentHex) {
    const accent = hexToRgb(accentHex);
    if (accent === null || rgbToHex(accent) === HOUSE_ACCENT) return null;
    const surfaces = SURFACES[theme] || SURFACES.light;
    const bg = hexToRgb(surfaces[0]);
    const white = [255, 255, 255];
    const button = buttonFill(accent, bg);
    const actionInk = readable(accent, surfaces, 4.5);
    const glyph = contrastRatio(white, accent) >= 3 ? CREAM : INK;
    return {
      "--accent": rgbToHex(accent),
      "--accent-strong": rgbToHex(button),
      "--accent-text": rgbToHex(actionInk),
      "--on-accent": contrastRatio(white, button) >= 4.5 ? WHITE : INK,
      // The wash under a hovered or pressed control (the client's _actionWash takes the
      // readable tone, not the raw accent, so a pale pick stays visible on the paper).
      "--active": "rgba(" + actionInk.map((v) => Math.round(v)).join(", ") + ", " +
        (theme === "dark" ? 0.16 : 0.12) + ")",
      "--logo-glyph": glyph === CREAM ? null : glyph,
    };
  }

  const VARIABLES = ["--accent", "--accent-strong", "--accent-text", "--on-accent", "--active", "--logo-glyph"];

  // Sets the derived tones on <html>; house or broken input removes the overrides, so the
  // stylesheet defaults answer again.
  function apply(theme, accentHex) {
    const derived = derive(theme, accentHex);
    const root = document.documentElement;
    for (const name of VARIABLES) {
      const value = derived ? derived[name] : null;
      if (value) root.style.setProperty(name, value);
      else root.style.removeProperty(name);
    }
  }

  /* ---------- persistence ---------- */

  function read() {
    try {
      return normalize(localStorage.getItem(ACCENT_KEY));
    } catch (_) {
      return null;
    }
  }

  function write(hex) {
    try {
      const normalized = normalize(hex);
      if (normalized === null || normalized === HOUSE_ACCENT) localStorage.removeItem(ACCENT_KEY);
      else localStorage.setItem(ACCENT_KEY, normalized);
    } catch (_) {}
  }

  // globalThis instead of window so the maths can be checked in a plain node run.
  const api = {
    HOUSE_ACCENT: HOUSE_ACCENT,
    ACCENT_KEY: ACCENT_KEY,
    normalize: normalize,
    read: read,
    write: write,
    apply: apply,
    derive: derive,
    contrastRatio: contrastRatio,
    hexToRgb: hexToRgb,
    rgbToHex: rgbToHex,
    hsvToRgb: hsvToRgb,
    rgbToHsv: rgbToHsv,
  };
  if (typeof window !== "undefined") window.SaphireAccent = api;
  if (typeof globalThis !== "undefined") globalThis.SaphireAccent = api;
})();