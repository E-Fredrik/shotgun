// Friends on the map: sends where this car is, when the driver switched that on, and draws the cars of friends.
import { COLOURS, SHAPES, Beacon, Pack, between, isLive, onMap, pause, readCar, status } from "./live.js";
import { distance, metres } from "./nav.js";
import { $, el, ico, store, toast } from "./ui.js";

const beacon = new Beacon(), pack = new Pack(), cars = new Map(), SVG = "http://www.w3.org/2000/svg";
/** What the rest of the app gives: friends, map, Marker, say, choose, home, trip, here. */
let app = null, people = [], peopleAt = 0, along = false, unsent = null, sentAt = 0, sending = false, lookAt = 0, looking = false, failed = false, page = null, rolling = 0;

const look = () => store.get("look", { shape: "hatch", colour: "blue" });
export const isSharing = () => store.get("live") === true;
const nowS = () => Date.now() / 1000;
/** Where the trip goes, while there is one. */
const goal = () => (["preview", "driving"].includes(app.trip.phase) && !app.trip.walk ? app.trip.place : null);

/** A car from above. Drawn here, so it belongs to nobody else. */
function drawCar(shape, colour, size = 44) {
  const [, w, l, r, top, end, bed, bedEnd] = SHAPES[shape], s = document.createElementNS(SVG, "svg"), x = (46 - w) / 2, y = (46 - l) / 2;
  const box = (x, y, w, h, r, fill, more = {}) => { const e = document.createElementNS(SVG, "rect"); for (const [k, v] of Object.entries({ x, y, width: w, height: h, rx: r, fill, ...more })) e.setAttribute(k, v); s.append(e); };
  s.setAttribute("viewBox", "0 0 46 46"); s.setAttribute("width", size); s.setAttribute("height", size); s.setAttribute("aria-hidden", "true");
  box(x, y, w, l, r, COLOURS[colour][1], { stroke: "#fff", "stroke-width": 2 });
  box(x + 2.5, y + top, w - 5, end - top, 4, "#10131a", { opacity: 0.82 }); box(x + 4, y + top + 6, w - 8, Math.max(3, end - top - 11), 2, COLOURS[colour][1]);
  if (bed) box(x + 3, y + bed, w - 6, bedEnd - bed, 2, "#10131a", { opacity: 0.55 });
  for (const side of [x + 1.5, x + w - 5.5]) box(side, y + 0.8, 4, 2.4, 1, "#fff6c8");
  return s;
}

// ---------- Mine ----------
export function startLive(given) {
  app = given;
  setInterval(tick, 1000);
  document.addEventListener("visibilitychange", () => { if (!document.hidden) lookAt = 0; });
  app.map.on("move", roll);
}
/** Every position of this phone goes through here. */
export function livePosition(here, course) {
  if (!goal()) along = false;
  if (!isSharing() || !app.friends.joined) return;
  const speed = here.told ?? here.kmh / 3.6;
  // A record that did not get through is tried again with the next one, else a parked car would look lost.
  unsent = beacon.next({ ...here, speed }, course, app.home(), look(), along ? goal() : null) ?? unsent;
  send();
}
async function send() {
  if (!unsent || sending || Date.now() - sentAt < 5000) return;
  const car = unsent; sending = true; sentAt = Date.now();
  try { await app.friends.sendCar(car); if (unsent === car) unsent = null; }
  catch (e) { if (e.status === 403 || e.code === "LOGGED_OUT") unsent = null; }
  finally { sending = false; if (!isSharing()) drop(); }
}
/** Takes the car off the server. Without a connection it goes on trying, also after a restart. */
async function drop() {
  unsent = null; store.set("liveDrop", true);
  if (sending || !app.friends.joined) return;
  sending = true;
  try { await app.friends.dropCar(); store.set("liveDrop", null); } catch (e) { if (e.status === 403 || e.code === "LOGGED_OUT") store.set("liveDrop", null); } finally { sending = false; refresh(); }
}
function share(on) {
  store.set("live", on || null); store.set("liveDrop", null); Object.assign(beacon, new Beacon()); along = false;
  if (!on) drop();
  refresh();
}
/** Before logging out: nobody can take the car off the server later. */
export async function leaveLive() {
  if (isSharing() || store.get("liveDrop")) { store.set("live", null); await Promise.race([drop(), new Promise((r) => setTimeout(r, 4000))]); }
  setPeople([]);
}

// ---------- Friends ----------
export function setPeople(players) {
  people = players.map(({ uid, name }) => ({ uid, name })); peopleAt = Date.now(); lookAt = 0;
  for (const [uid, c] of cars) if (!people.some((p) => p.uid === uid)) { c.mark?.remove(); cars.delete(uid); }
  drawTrails();
}
const reads = (more = 0) => { const day = new Date().toISOString().slice(0, 10), c = store.get("liveReads"), n = (c?.day === day ? c.n : 0) + more; if (more) store.set("liveReads", { day, n }); return n; };
const known = () => people.map((p) => ({ ...p, car: cars.get(p.uid)?.car ?? null }));

async function tick() {
  if (!app.friends.joined) { if (cars.size || people.length) setPeople([]); return; }
  if (store.get("liveDrop") && Date.now() - sentAt > 10000) { sentAt = Date.now(); drop(); }
  if (unsent) send();
  if (document.hidden || looking || Date.now() < lookAt) return;
  looking = true;
  try {
    // Who is a friend changes seldom.
    if (Date.now() - peopleAt > 900000) { await app.reload(); reads(people.length * 3 + 2); }
    reads(people.length * 2);
    const got = await Promise.all(people.map((p) => app.friends.readCar(p.uid).then((d) => [p, readCar(d)])));
    for (const [p, car] of got) if (people.includes(p)) place(p, car);
    failed = false; talk();
  } catch { failed = true; }
  looking = false;
  lookAt = Date.now() + pause([...cars.values()].map((c) => c.car), nowS(), reads()) * 1000;
  drawTrails(); roll(); refresh();
}
function talk() {
  const here = app.here(), to = app.trip.phase === "driving" && goal();
  const text = here && pack.hint(here.at, to ? to.at : null, known(), nowS());
  if (text) { toast(text); app.say(text); }
}
function place({ uid, name }, car) {
  const c = cars.get(uid) ?? { trail: [] }, before = c.car;
  c.car = car; cars.set(uid, c);
  if (!onMap(car, nowS())) { c.mark?.remove(); c.mark = null; c.trail = []; c.shown = null; return; }
  if (before?.when !== car.when || !c.shown) { c.from = c.shown ?? null; c.movedAt = Date.now(); }
  const end = c.trail.at(-1);
  if (car.drives && (!end || metres(end, car.at) > 15)) c.trail = [...(end && metres(end, car.at) > 1000 ? [] : c.trail), car.at].slice(-14);
  if (!c.mark || c.drawn !== car.shape + car.colour) {
    c.mark?.remove(); c.drawn = car.shape + car.colour;
    c.pic = drawCar(car.shape, car.colour); c.mark = new app.Marker({ element: el(".mate", {}, c.pic, el("span.one", {}, name)), subpixelPositioning: true }).setLngLat(car.at).addTo(app.map);
  }
  c.mark.getElement().classList.toggle("still", !isLive(car, nowS()));
  c.mark.getElement().setAttribute("aria-label", `${name}, ${status(car, nowS())}`);
}
function roll() { rolling ||= requestAnimationFrame(frame); }
/** Between two looks each car goes on from where it was drawn to its new place. */
function frame() {
  rolling = 0; let moving = false;
  for (const c of cars.values()) {
    if (!c.mark) continue;
    const t = (Date.now() - c.movedAt) / 10000; c.shown = between(c.from, c.car, t);
    c.mark.setLngLat(c.shown.at); c.pic.style.transform = `rotate(${c.shown.course - app.map.getBearing()}deg)`;
    if (t < 1 && c.from) moving = true;
  }
  if (moving && ["dash", "drive"].includes(document.body.dataset.page)) roll();
}
const LAYERS = [["trail-glow", 14, 0.28], ["trail", 4.5, 0.95]];
/** Called when the map has a new style, which forgets all lines. */
export function liveLayers(before) {
  app.map.addSource("trails", { type: "geojson", data: { type: "FeatureCollection", features: [] } });
  for (const [id, width, opacity] of LAYERS) app.map.addLayer({ id, type: "line", source: "trails", layout: { "line-join": "round", "line-cap": "round" }, paint: { "line-color": ["get", "color"], "line-width": width, "line-blur": id === "trail" ? 0 : 6, "line-opacity": ["*", opacity, ["get", "fade"]] } }, before);
  drawTrails();
}
/** The way a car came while this page looked. It fades out at its end and is saved nowhere. */
function drawTrails() {
  const features = [];
  for (const c of cars.values()) if (c.mark && isLive(c.car, nowS())) for (let i = 1; i < c.trail.length; i++) features.push({ type: "Feature", properties: { color: COLOURS[c.car.colour][1], fade: i / (c.trail.length - 1) }, geometry: { type: "LineString", coordinates: [c.trail[i - 1], c.trail[i]] } });
  app?.map.getSource("trails")?.setData({ type: "FeatureCollection", features });
}

// ---------- Page ----------
/** put: fills the part of the TripRank page. Null when another part is open. */
export function showLive(put) { page = put; if (put) { lookAt = 0; refresh(); } }
function refresh() { if (page && $("#rankpart")) draw(); }
const onOff = (on, title, detail, icon, run) => el("button.tile", { ariaPressed: String(on), onclick: run }, el("span.badge", { style: `background:${on ? "#1f9e3a" : "#636366"}` }, ico(icon)), el("div", {}, title, el("small", {}, detail)));
function draw() {
  const on = isSharing(), mine = look(), to = goal(), here = app.here(), list = known().sort((a, b) => (isLive(b.car, nowS()) - isLive(a.car, nowS())) || (b.car?.when ?? 0) - (a.car?.when ?? 0) || a.name.localeCompare(b.name));
  const pick = (key, value, label, inside) => el("button.pick", { ariaLabel: label, ariaPressed: String(mine[key] === value), onclick: () => { store.set("look", { ...look(), [key]: value }); refresh(); } }, inside);
  page(
    onOff(on, "Friends see my car while I drive", on ? "On. Tap to hide your car right away" : store.get("liveDrop") ? "Off. Your car leaves the server when there is a connection" : "Off. Nobody sees where you are", "drive", () => {
      if (on) return share(false);
      if (confirm(`All your friends (${people.length}) will see where you drive and where you park, each time this page is open, until you switch it off.\n\n${app.home() ? "Around Home, 300 m, no place is sent." : "You have not saved Home. Save it first, and nobody sees your car near it."}\n\nSwitch it on?`)) share(true);
    }),
    on && !app.home() && el("p.say", { role: "status" }, "Save Home under Search. Then nobody sees your car within 300 m of it."),
    on && to && onOff(along, along ? `Friends see that you go to ${to.name}` : "Take friends along", along ? "Tap to keep it to yourself" : `They see ${to.name} and can drive there too`, "flag", () => { along = !along; refresh(); }),
    failed && el("p.say", { role: "status" }, "No connection. Places may be old"),
    list.map(({ uid, name, car }) => el(".tile.mate-row", { "data-uid": uid }, el("span.carpic", {}, drawCar(car?.shape ?? "hatch", car?.colour ?? "black", 40)), el("div", {}, el("div.one", {}, name), el("small", { className: isLive(car, nowS()) ? "live" : "" }, [status(car, nowS()), onMap(car, nowS()) && here && distance(metres(here.at, car.at)), isLive(car, nowS()) && car.goal && `to ${car.goal.name}`].filter(Boolean).join(", "))),
      isLive(car, nowS()) && car.goal ? el("button.soft", { onclick: () => { $("#form").close(); app.choose({ name: car.goal.name, detail: `With ${name}`, at: car.goal.at }); along = isSharing(); } }, "Drive there too")
        : onMap(car, nowS()) && el("button.soft", { onclick: () => { $("#form").close(); app.show(car.at); } }, "Show"))),
    !list.length && el("p.dim", {}, "Add a friend under Ranks. When they switch this on too, their car shows up on your map."),
    el("h2", {}, "My car"), el(".picks", {}, Object.entries(SHAPES).map(([k, [label]]) => pick("shape", k, label, drawCar(k, mine.colour, 44)))),
    el(".picks", {}, Object.entries(COLOURS).map(([k, [label, color]]) => pick("colour", k, label, el("i", { style: `background:${color}` })))),
    el("p.dim", {}, "Only accepted friends see it, and only the last place. There is no trail on the server and no speed. In the browser it works while this page is open. Places are up to 20 seconds old, so never drive by them."));
}
