import { icon } from "./icons.js";

export const UNKNOWN_ARTIST = "Unbekannter Künstler";
const THEME_KEY = "saphire.theme";

export function byId(id) {
  return document.getElementById(id);
}

export function esc(value) {
  return String(value ?? "").replace(/[&<>"']/g, (ch) => ({
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  })[ch]);
}

export function clamp(value, min, max) {
  return Math.min(max, Math.max(min, value));
}

export function firstRune(value) {
  const text = String(value ?? "").trim();
  if (!text) return "?";
  return String.fromCodePoint(text.codePointAt(0));
}

export function monogram(name, cls = "", size = null) {
  const text = String(name ?? "").trim();
  const seed = [...text].reduce((sum, ch) => sum + ch.codePointAt(0), 0);
  const tint = seed % 5;
  const style = size ? ` style="--size:${size}px"` : "";
  return `<span class="monogram${cls ? " " + cls : ""}" data-tint="${tint}"${style} aria-hidden="true">${esc(firstRune(text))}</span>`;
}

export function eqMarkup() {
  return '<span class="eq" aria-hidden="true"><i></i><i></i><i></i></span>';
}

export function fmtDuration(ms) {
  if (!Number.isFinite(ms) || ms <= 0) return "–";
  const seconds = Math.floor(ms / 1000);
  return `${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`;
}

export function clock(seconds) {
  const total = Math.max(0, Math.floor(seconds || 0));
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, "0")}`;
}

export function artistOf(track) {
  const artist = String(track?.artist ?? "").trim();
  return artist || UNKNOWN_ARTIST;
}

export function albumOf(track) {
  return String(track?.album ?? "").trim();
}

export function plural(count, one, many) {
  return `${count} ${count === 1 ? one : many}`;
}

export function debounce(fn, wait = 120) {
  let timer = 0;
  return (...args) => {
    clearTimeout(timer);
    timer = setTimeout(() => fn(...args), wait);
  };
}

/* ---------- Theme ---------- */

export function themeChoice() {
  try {
    return localStorage.getItem(THEME_KEY) || "system";
  } catch (_) {
    return "system";
  }
}

export function resolvedTheme(choice = themeChoice()) {
  if (choice === "light" || choice === "dark") return choice;
  return matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
}

export function applyTheme(choice = themeChoice()) {
  const theme = resolvedTheme(choice);
  document.documentElement.dataset.theme = theme;
  document.documentElement.style.colorScheme = theme;
  // The accent tones derive from the surfaces, so a theme switch re-derives them; the house
  // terracotta removes the overrides and the hand-tuned palette in style.css stands.
  window.SaphireAccent?.apply(theme, window.SaphireAccent.read());
  return theme;
}

export function setThemeChoice(choice) {
  try {
    localStorage.setItem(THEME_KEY, choice);
  } catch (_) {}
  applyTheme(choice);
}

/* ---------- Toasts ---------- */

const toastRoot = byId("toasts");
const activeToasts = [];

export function toast(message, { tone = "info", timeout = 3200 } = {}) {
  if (!toastRoot) return;
  const name = tone === "error" ? "alert" : tone === "ok" ? "check" : "music";
  const node = document.createElement("div");
  node.className = `toast ${tone === "error" ? "error" : tone === "ok" ? "ok" : ""}`;
  node.innerHTML = `${icon(name)}<div class="grow">${esc(message)}</div>`;
  toastRoot.appendChild(node);
  activeToasts.push(node);
  while (activeToasts.length > 3) activeToasts.shift()?.remove();
  const remove = () => {
    const index = activeToasts.indexOf(node);
    if (index >= 0) activeToasts.splice(index, 1);
    node.remove();
  };
  setTimeout(remove, timeout);
  node.addEventListener("click", remove);
  return node;
}

/* ---------- Dialogs ---------- */

const dialogEl = byId("dialog");
if (dialogEl) {
  dialogEl.addEventListener("click", (event) => {
    if (event.target === dialogEl) dialogEl.close();
  });
}

export function openDialog({ title, sub = "", body = "", actions = "", className = "" } = {}) {
  if (!dialogEl) return null;
  // A dialog can open another one (the account menu asks before logging out). Replacing the
  // content of an already modal dialog keeps it in the top layer; closing and reopening the
  // same <dialog> synchronously is not reliable.
  const wasOpen = dialogEl.open;
  dialogEl.className = `dialog${className ? " " + className : ""}`;
  dialogEl.innerHTML = `
    <div class="modal-card">
      <div class="modal-head">
        <h2>${esc(title || "")}</h2>
        <button type="button" class="btn-icon" data-dialog-close aria-label="Schließen">${icon("close")}</button>
      </div>
      ${sub ? `<p class="modal-sub">${esc(sub)}</p>` : ""}
      ${body ? `<div class="modal-body">${body}</div>` : ""}
      ${actions ? `<div class="modal-actions">${actions}</div>` : ""}
    </div>`;
  dialogEl.querySelectorAll("[data-dialog-close]").forEach((button) => {
    button.addEventListener("click", () => dialogEl.close());
  });
  if (!wasOpen) dialogEl.showModal();
  return dialogEl;
}

export function closeDialog() {
  dialogEl?.close();
}

export function isDialogOpen() {
  return Boolean(dialogEl?.open);
}

export function confirmDialog({
  title,
  message,
  confirmLabel = "Löschen",
  cancelLabel = "Abbrechen",
  danger = true,
} = {}) {
  return new Promise((resolve) => {
    let settled = false;
    const finish = (value) => {
      if (settled) return;
      settled = true;
      dialogEl?.close();
      resolve(value);
    };
    const dialog = openDialog({
      title,
      body: `<p>${esc(message || "")}</p>`,
      actions: `
        <button type="button" class="btn" data-cancel>${esc(cancelLabel)}</button>
        <button type="button" class="btn ${danger ? "btn-danger" : "btn-primary"}" data-confirm>${esc(confirmLabel)}</button>`,
    });
    dialog?.querySelector("[data-cancel]")?.addEventListener("click", () => finish(false));
    dialog?.querySelector("[data-confirm]")?.addEventListener("click", () => finish(true));
    dialog?.addEventListener("close", () => finish(false), { once: true });
  });
}

export function promptDialog({
  title,
  label,
  value = "",
  confirmLabel = "Speichern",
  maxLength = 100,
  placeholder = "",
} = {}) {
  return new Promise((resolve) => {
    let settled = false;
    const finish = (result) => {
      if (settled) return;
      settled = true;
      dialogEl?.close();
      resolve(result);
    };
    const dialog = openDialog({
      title,
      body: `
        <form id="prompt-form" data-prompt-form>
          <label class="field">
            <span>${esc(label || "")}</span>
            <input name="value" maxlength="${maxLength}" value="${esc(value)}" placeholder="${esc(placeholder)}" autocomplete="off" required>
          </label>
        </form>`,
      actions: `
        <button type="button" class="btn" data-cancel>Abbrechen</button>
        <button type="submit" class="btn btn-primary" form="prompt-form" data-confirm>${esc(confirmLabel)}</button>`,
    });
    const form = dialog?.querySelector("[data-prompt-form]");
    const input = form?.querySelector("input");
    form?.addEventListener("submit", (event) => {
      event.preventDefault();
      const text = input?.value.trim() || "";
      if (!text) return;
      finish(text);
    });
    dialog?.querySelector("[data-cancel]")?.addEventListener("click", () => finish(null));
    dialog?.addEventListener("close", () => finish(null), { once: true });
    setTimeout(() => input?.focus(), 30);
  });
}

/* ---------- Small DOM helpers ---------- */

export function setHTML(target, html) {
  if (!target) return;
  target.innerHTML = html;
}

export function setPressed(button, active) {
  if (!button) return;
  button.classList.toggle("active", active);
  button.setAttribute("aria-pressed", active ? "true" : "false");
}

export function rangeFill(input) {
  if (!input) return;
  const min = Number(input.min || 0);
  const max = Number(input.max || 100);
  const value = Number(input.value || 0);
  const percent = max > min ? ((value - min) / (max - min)) * 100 : 0;
  input.style.setProperty("--fill", `${percent}%`);
}
