// Small page helpers. Text from other servers only ever goes in as text, never as HTML.
export const $ = (q, from = document) => from.querySelector(q);

export function el(tag, props = {}, ...children) {
  const [name, ...classes] = tag.split(".");
  const e = document.createElement(name || "div");
  if (classes.length) e.className = classes.join(" ");
  for (const [k, v] of Object.entries(props)) {
    if (v == null) continue;
    if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
    else if (k in e && k !== "list") e[k] = v;
    else e.setAttribute(k, v);
  }
  e.append(...children.flat().filter((c) => c != null && c !== false));
  return e;
}

/** "turn-left" draws the "turn" symbol mirrored. */
export function setIcon(svg, name) {
  const [shape, side] = name.split("-");
  svg.classList.toggle("flip", side === "left");
  svg.firstElementChild.setAttribute("href", "#i-" + shape);
}
export function ico(name) {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("class", "ico"); svg.setAttribute("aria-hidden", "true");
  svg.append(document.createElementNS("http://www.w3.org/2000/svg", "use"));
  setIcon(svg, name);
  return svg;
}
export const round = (label, icon, onclick) => el("button.round", { ariaLabel: label, onclick }, ico(icon));

/** Everything saved on this phone. Damaged data counts as empty. */
export const store = {
  get(key, fallback) { try { return JSON.parse(localStorage.getItem("shotgun." + key)) ?? fallback; } catch { return fallback; } },
  set(key, value) { try { value == null ? localStorage.removeItem("shotgun." + key) : localStorage.setItem("shotgun." + key, JSON.stringify(value)); } catch {} },
};

let toastTimer;
export function toast(text, stay = 4500) {
  const t = $("#toast");
  t.textContent = text; t.hidden = false;
  clearTimeout(toastTimer); toastTimer = setTimeout(() => (t.hidden = true), stay);
}
