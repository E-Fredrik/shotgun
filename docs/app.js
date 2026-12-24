import * as maplibregl from "./vendor/maplibre-gl.mjs";
import { Announcer, Tracker, dialable, distance, duration, googlePlace, metres } from "./nav.js";
import { mapStyle } from "./mapstyle.js";
import { logOut, spotifyLoggedIn, startMusic } from "./music.js";
import { findKind, findPlaces, rankPlaces } from "./places.js";
import { $, el, ico, round, setIcon, store, toast } from "./ui.js";

const body = document.body;
const settings = store.get("settings", { driver: "right", muted: false });
const save = () => { store.set("settings", settings); body.dataset.driver = settings.driver; };

// ---------- Pages ----------
let appPage = 0;
function go(page) {
  body.dataset.page = page;
  for (const b of document.querySelectorAll("#dock button")) b.toggleAttribute("aria-current", b.dataset.go === page);
  // Like CarPlay: the last button shows the dashboard, and on the dashboard it shows all apps.
  const last = $("#switch"), onDash = page === "dash";
  last.dataset.go = onDash ? "apps" : "dash"; last.ariaLabel = onDash ? "All apps" : "Dashboard";
  $("#trip").classList.remove("open");
  if (page === "apps") renderApps(); else appPage = 0;
  renderDots();
  if (onDash || page === "drive") { following = true; aim(); }
}
$("#open-map").onclick = $("#turn").onclick = () => go("drive");
$("#dock").addEventListener("click", (e) => { const b = e.target.closest("[data-go]"); if (b) go(b.dataset.go); });
$("#strip").onclick = () => go("drive");
const time = (date) => date.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });
const showTime = () => ($("#clock").textContent = time(new Date()));
setInterval(showTime, 5000); showTime();
// Safari tells no page how full the battery is. Browsers that do get it under the clock.
navigator.getBattery?.().then((b) => {
  const show = () => { $("#power").hidden = false; $("#power").textContent = `${Math.round(b.level * 100)}%`; };
  b.addEventListener("levelchange", show); show();
}, () => {});

// ---------- Trip state ----------
// phase: idle | loading | preview | driving | arrived | failed. stops: places to pass on the way to place, in order.
const trip = { phase: "idle", place: null, stops: [], routes: [], chosen: 0, reason: "", tracker: null, now: null, request: 0, off: 0, lastReroute: 0, rerouting: false };
let here = null, speed = 0, course = 0, following = true, denied = false, announcer = new Announcer();

function set(phase, more = {}) { Object.assign(trip, { phase }, more); body.dataset.phase = phase; following = true; draw(); renderTrip(); aim(); }

function choose(place) {
  store.set("recents", [place, ...store.get("recents", []).filter((p) => p.name !== place.name || metres(p.at, place.at) > 30)].slice(0, 12));
  return plan(place, []);
}

async function plan(place, stops) {
  const mine = ++trip.request;
  stopTalking();
  go("drive");
  set("loading", { place, stops, routes: [], chosen: 0, tracker: null, now: null });
  const from = await firstFix();
  if (mine !== trip.request) return;
  if (!from) return set("failed", { reason: denied ? "Location is off, so there is no starting point." : "Your position is not known yet. Try again outside." });
  try {
    const routes = await findRoutes([from, ...stops.map((s) => s.at), place.at]);
    if (mine === trip.request) set("preview", { routes });
  } catch (e) { if (mine === trip.request) set("failed", { reason: e.message }); }
}

function addStop(place) {
  if (trip.phase === "driving") {
    // On the road, a new stop comes first.
    trip.stops.unshift(place);
    renderTrip(); draw();
    reroute(true);
  } else plan(trip.place, [...trip.stops, place]);
}
function removeStop(place) {
  const left = trip.stops.filter((s) => s !== place);
  if (trip.phase !== "driving") return plan(trip.place, left);
  trip.stops = left;
  renderTrip(); draw();
  reroute(true);
}

async function findRoutes(points) {
  // Start the way the car is already driving. Some places cannot, so then without it.
  if (speed > 2 && here.heading != null) {
    const ahead = await askRoutes(points, `&bearings=${Math.round(here.heading) % 360},60${";".repeat(points.length - 1)}`).catch(() => null);
    if (ahead) return ahead;
  }
  return askRoutes(points, "");
}
async function askRoutes(points, extra) {
  const path = points.map((p) => p.map((n) => n.toFixed(6)).join(",")).join(";");
  const ask = async (base, wait) => {
    await new Promise((r) => setTimeout(r, wait));
    const r = await fetch(`${base}${path}?overview=full&geometries=geojson&steps=true&alternatives=${points.length === 2}${extra}`, { signal: AbortSignal.timeout(12000) });
    const j = await r.json();
    // The server moves far-off points to the nearest road. Across a sea that is no real answer.
    if (j.code === "NoRoute" || (j.code === "Ok" && j.waypoints.some((w) => w.distance > 5000))) return null;
    if (j.code !== "Ok" || j.routes[0].geometry.coordinates.length < 2) throw new Error(j.code);
    return j.routes;
  };
  // Two free servers with the same answers. When the first is slow, the second one is asked too and the quicker one wins.
  const routes = await Promise.any([ask("https://router.project-osrm.org/route/v1/driving/", 0), ask("https://routing.openstreetmap.de/routed-car/route/v1/driving/", 2500)])
    .catch(() => { throw new Error("Could not get a route. Check your internet connection."); });
  if (!routes) throw new Error("No road route to this place.");
  return routes;
}

const track = () => new Tracker(trip.routes[trip.chosen], trip.stops.map((s) => s.name));
function start() {
  announcer = new Announcer();
  const tracker = track();
  // iOS only lets a page speak after a tap, and this is that tap.
  say(tracker.start);
  set("driving", { tracker, off: 0, rerouting: false });
  if (here) follow();
  keepAwake();
}
function end() { scale = 0; trip.request++; stopTalking(); set("idle", { place: null, stops: [], routes: [], tracker: null, now: null, rerouting: false }); }

function follow() {
  if (trip.phase !== "driving") return;
  const p = (trip.now = trip.tracker.update(here.at));
  const onRoute = p.off < 40;
  if (onRoute) course = p.heading;
  // A stop also counts as reached when parked next to it, away from the road.
  const next = trip.stops[0];
  if (next && (p.reached || (!onRoute && metres(here.at, next.at) < 120))) {
    say(`You have reached ${next.name}. The route goes on.`);
    trip.stops = trip.stops.slice(1);
    if (trip.tracker.stops.length > trip.stops.length) trip.tracker.stops.shift();
    renderTrip(); draw();
  }
  if (p.left < 30 && onRoute) {
    say(`You have arrived at ${trip.place.name}`);
    store.set("car", { at: here.at, when: Date.now() });
    return set("arrived", { routes: [], stops: [], tracker: null, now: null });
  }
  // Off the road counts fully, driving the route backwards counts half: a U-turn looks like that for a moment.
  if (here.accuracy > 50 || (p.off <= 50 && !p.wrongWay)) trip.off = 0;
  else trip.off += p.off > 50 ? 1 : 0.5;
  if (trip.off >= 3) reroute();
  else if (onRoute) { const text = announcer.phrase(p, speed); if (text) say(text); }
  renderTurn();
}

/** now: the driver changed the stops, so do not wait for the pause between two new routes. */
async function reroute(now = false) {
  if (!here || (!now && (trip.rerouting || Date.now() - trip.lastReroute < 10000))) return;
  Object.assign(trip, { rerouting: true, lastReroute: Date.now() });
  const mine = ++trip.request, stops = trip.stops;
  renderTurn();
  // No signal: the old route stays on screen and the next positions try again.
  const routes = await findRoutes([here.at, ...stops.map((s) => s.at), trip.place.at]).catch(() => null);
  if (mine !== trip.request || trip.phase !== "driving") return;
  trip.rerouting = false;
  if (!routes) { if (now) toast("No route to that stop right now"); return renderTurn(); }
  // A stop may have been reached while waiting.
  if (stops !== trip.stops) return reroute(true);
  Object.assign(trip, { routes, chosen: 0, off: 0 });
  trip.tracker = track();
  announcer = new Announcer();
  draw(); follow(); aim();
}

// ---------- Voice ----------
const canTalk = "speechSynthesis" in window;
function say(text) {
  if (settings.muted || !canTalk) return;
  // Asks iOS to lower the music while speaking instead of stopping it.
  try { if (navigator.audioSession) navigator.audioSession.type = "transient"; } catch {}
  const u = new SpeechSynthesisUtterance(text);
  u.lang = "en-US";
  speechSynthesis.speak(u);
}
const stopTalking = () => canTalk && speechSynthesis.cancel();
function toggleVoice() { settings.muted = !settings.muted; if (settings.muted) stopTalking(); save(); renderTrip(); }

// ---------- Position and screen ----------
if ("geolocation" in navigator) {
  navigator.geolocation.watchPosition((p) => {
    const at = [p.coords.longitude, p.coords.latitude], before = here;
    denied = false;
    speed = Math.max(0, p.coords.speed ?? 0);
    const heading = Number.isFinite(p.coords.heading) && speed > 1 ? p.coords.heading : null;
    here = { at, accuracy: p.coords.accuracy, heading, when: Date.now(), standing: p.coords.speed != null && p.coords.speed < 1 };
    if (heading != null) course = heading;
    here.kmh = Math.round(3.6 * (p.coords.speed ?? pace(before, here)));
    if (!before && trip.phase === "idle") { renderTrip(); map.jumpTo({ center: at, zoom: 15, padding: room() }); }
    follow(); draw(); aim(false); showSpeed();
  }, (e) => { if (e.code === 1) { denied = true; here = null; renderTrip(); } }, { enableHighAccuracy: true, maximumAge: 1000 });
} else denied = true;

/** Metres per second from two positions, for when the phone gives no speed. A step smaller than the GPS error is standing still. */
const pace = (a, b) => { const step = a ? metres(a.at, b.at) : 0; return step > Math.min(b.accuracy, 15) / 2 ? step / Math.max(0.5, (b.when - a.when) / 1000) : 0; };
function showSpeed() { const off = lost(); $("#speed b").textContent = off ? "--" : here.kmh; $("#speed").classList.toggle("fast", !off && settings.limit > 0 && here.kmh > settings.limit); }

/** Old positions must not look like live guidance. Standing still, the last one stays true for a while. */
const lost = () => denied || !here || Date.now() - here.when > (here.standing ? 60000 : 10000);
setInterval(() => { showSpeed(); if (trip.phase === "driving") renderTurn(); }, 2000);

async function firstFix() {
  for (let i = 0; i < 50 && !here && !denied; i++) await new Promise((r) => setTimeout(r, 200));
  return here?.at;
}
let lock, refusals = 0, touched = false;
/** Keeps the screen on. After coming back from another app, iOS can refuse this until the screen is touched once
    (webkit.org/b/255363). So: ask again and again, and tell the driver when a touch is needed. */
async function keepAwake() {
  if (document.hidden || !navigator.wakeLock || (lock && !lock.released)) return;
  try {
    lock = await navigator.wakeLock.request("screen");
    lock.addEventListener("release", () => setTimeout(keepAwake, 500));
    if (refusals > 1) $("#toast").hidden = true;
    refusals = 0;
  } catch {
    if (++refusals === 2 && !touched) toast("Tap the screen once so it stays on", 60000);
    // A touch did not help either: say what does, once.
    else if (touched && refusals > 2 && refusals < 1000) { refusals = 1000; toast("Your iPhone may turn the screen off. Set Auto-Lock to Never while you drive", 9000); }
  }
}
document.addEventListener("pointerdown", () => (touched = true), true);
document.addEventListener("visibilitychange", () => { touched = false; refusals = 0; });
for (const e of ["visibilitychange", "pointerdown", "click"]) document.addEventListener(e, keepAwake);
for (const e of ["pageshow", "focus"]) window.addEventListener(e, keepAwake);
setInterval(keepAwake, 5000);

// ---------- Map ----------
// Light by day because it is easier to read in the sun. 6:00 to 18:00 is right near the equator.
const isNight = () => { const h = new Date().getHours(); return h < 6 || h >= 18; };
let night = isNight();
maplibregl.setWorkerUrl(new URL("./vendor/maplibre-gl-worker.mjs", import.meta.url).href);
const map = new maplibregl.Map({ container: "map", style: { version: 8, sources: {}, layers: [] }, center: store.get("recents", [])[0]?.at ?? [112.7378, -7.2575], zoom: 11, attributionControl: false, pitchWithRotate: false });
async function dress() {
  body.toggleAttribute("data-night", night);
  try { map.setStyle(await mapStyle(night), { diff: false }); }
  // Bad signal at the start: keep trying, or the map would stay empty for the whole drive.
  catch { setTimeout(dress, 4000); }
}
dress();
setInterval(() => { if (isNight() !== night) { night = !night; dress(); } }, 60000);

/** Everything of ours goes under the names but over all roads and bridges. */
function firstLabel() {
  const layers = map.getStyle().layers;
  return layers[layers.findLastIndex((l) => l.type === "line" || l.type === "fill") + 1]?.id;
}
const line = (coords) => ({ type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: coords } });
map.on("style.load", () => {
  if (map.getSource("route") || !map.getSource("openmaptiles")) return;
  const smooth = { "line-join": "round", "line-cap": "round" };
  const labels = firstLabel();
  const wide = (n) => ["interpolate", ["linear"], ["zoom"], 10, n * 0.55, 17, n * 1.5];
  for (const [id, color, width] of [["other", night ? "#6b7385" : "#9db7d6", 7], ["edge", "#0a4fae", 12], ["route", "#1e8bff", 8.5]]) {
    map.addSource(id, { type: "geojson", data: line([]) });
    map.addLayer({ id, type: "line", source: id, layout: smooth, paint: { "line-color": color, "line-width": wide(width) } }, labels);
  }
  showTraffic(labels);
  draw();
});
// A finger on the map stops the following until the driver asks for it again.
for (const e of ["dragstart", "rotatestart", "pitchstart", "zoomstart"]) map.on(e, (x) => { if (x.originalEvent) { following = false; $("#centre").hidden = false; } });
$("#centre").onclick = () => { following = true; aim(); };
$("#traffic").onclick = askTraffic;
// On the dashboard a tap on the map opens Maps. Dragging and pinching move the map there too.
map.on("click", () => { if (body.dataset.page === "dash") go("drive"); });
let scale = 0, movedAt = 0;
for (const [i, b] of document.querySelectorAll("#zoom button").entries()) b.onclick = () => {
  const step = i ? -0.8 : 0.8;
  // While following the car the wish is kept, so the next position does not undo it.
  if (following && trip.phase === "driving") { scale = Math.max(-5, Math.min(2, scale + step)); return aim(); }
  following = false; $("#centre").hidden = false; map.easeTo({ zoom: map.getZoom() + step, duration: 250 });
};
// On the way, a map that was moved goes back to the car by itself.
map.on("moveend", (e) => { $("#map").dataset.zoom = map.getZoom().toFixed(2); if (e.originalEvent) movedAt = Date.now(); });
setInterval(() => { if (!following && trip.phase === "driving" && Date.now() - movedAt > 15000) { following = true; aim(); } }, 1000);

// ---------- Traffic ----------
// Live traffic is not free without an account anywhere. TomTom's free plan needs only an email address.
function showTraffic(before = firstLabel()) {
  const key = store.get("tomtom"), on = !!key && settings.traffic !== false;
  for (const b of document.querySelectorAll("[aria-label=Traffic]")) b.setAttribute("aria-pressed", on);
  for (const [id, path] of [["flow", "flow/relative"], ["incidents", "incidents/s3"]]) {
    if (map.getLayer(id)) map.removeLayer(id);
    if (map.getSource(id)) map.removeSource(id);
    if (!on || !map.getSource("route")) continue;
    map.addSource(id, { type: "raster", tileSize: 256, tiles: [`https://api.tomtom.com/traffic/map/4/tile/${path}/{z}/{x}/{y}.png?key=${encodeURIComponent(key)}`], maxzoom: 20 });
    map.addLayer({ id, type: "raster", source: id }, before);
  }
}
// The tiles keep changing: get new ones every two minutes while someone is looking.
setInterval(() => { if (!document.hidden && store.get("tomtom") && settings.traffic !== false) showTraffic(); }, 120000);
map.on("error", (e) => {
  if (["flow", "incidents"].includes(e.sourceId) && [401, 403].includes(e.error?.status) && store.get("tomtom")) { store.set("tomtom", null); showTraffic(); toast("TomTom did not accept that key"); }
});
function askTraffic() {
  if (store.get("tomtom")) { settings.traffic = settings.traffic === false; save(); showTraffic(); return; }
  const centre = map.getCenter();
  form("Live traffic", (close) => {
    const key = el("input", { placeholder: "TomTom key", ariaLabel: "TomTom key", autocomplete: "off", spellcheck: false, maxLength: 64 });
    return [el(".setup", { style: "grid-column:1/-1" },
      el("p", {}, "See the traffic right now, without any setup:"),
      el("a.big", { href: `https://www.google.com/maps/@?api=1&map_action=map&center=${centre.lat.toFixed(5)},${centre.lng.toFixed(5)}&zoom=14&layer=traffic`, target: "_blank", rel: "noopener", onclick: close }, "Open traffic in Google Maps"),
      el("p", {}, "To see it on this map: make a free account at ", el("a", { href: "https://developer.tomtom.com/user/register", target: "_blank", rel: "noopener", style: "color:var(--blue)" }, "developer.tomtom.com"), " (no credit card), then paste your key here. It stays on this phone."),
      el(".row", {}, key, el("button.big", { onclick: () => {
        const k = key.value.trim();
        if (!/^[\w-]{16,64}$/.test(k)) return toast("That does not look like a TomTom key");
        store.set("tomtom", k); settings.traffic = true; save(); showTraffic(); close();
      } }, "Save")))];
  });
}

const NONE = [];
const me = new maplibregl.Marker({ element: el(".me") }), goal = new maplibregl.Marker({ color: "#e5352d" });
const carMark = new maplibregl.Marker({ element: el(".pin", {}, ico("drive")), rotationAlignment: "map", pitchAlignment: "viewport" });
const roadSign = new maplibregl.Marker({ element: el(".road"), anchor: "top" });
let stopMarks = [], markedStops = NONE;
let ahead = { tracker: null, along: 0, line: NONE };
/** The chosen route. On the way only what is still to come: the road behind the car disappears. */
function roadAhead() {
  const t = trip.tracker;
  if (trip.phase !== "driving" || !t) return trip.routes[trip.chosen]?.geometry.coordinates ?? NONE;
  if (ahead.tracker !== t || Math.abs(ahead.along - t.along) > 2) ahead = { tracker: t, along: t.along, line: t.ahead() };
  return ahead.line;
}
function draw() {
  if (map.getSource("route")) {
    const route = roadAhead(), other = trip.phase === "preview" ? trip.routes[trip.chosen ? 0 : 1]?.geometry.coordinates ?? NONE : NONE;
    if (map.getSource("route").shown !== route || map.getSource("other").shown !== other) { map.getSource("other").setData(line(other)); map.getSource("edge").setData(line(route)); map.getSource("route").setData(line(route)); map.getSource("route").shown = route; map.getSource("other").shown = other; }
  }
  if (markedStops !== trip.stops) {
    markedStops = trip.stops;
    stopMarks.forEach((m) => m.remove());
    stopMarks = trip.stops.map((s) => new maplibregl.Marker({ element: el(".stop-mark") }).setLngLat(s.at).addTo(map));
  }
  trip.place ? goal.setLngLat(trip.place.at).addTo(map) : goal.remove();
  const driving = trip.phase === "driving";
  const spot = driving && trip.now?.off < 40 ? trip.now.point : here?.at;
  const road = driving && trip.now?.off < 40 ? trip.now.road : "";
  if (road && spot) { roadSign.getElement().textContent = road; roadSign.setLngLat(spot).addTo(map); } else roadSign.remove();
  if (!spot) { me.remove(); carMark.remove(); return; }
  (driving ? me : carMark).remove();
  (driving ? carMark.setRotation(course) : me).setLngLat(spot).addTo(map);
}
/** The part of the map that nothing covers. The car and the route stay inside it. */
function room() {
  const box = (q) => $(q).getBoundingClientRect(), bar = $("#trip").hidden ? null : box("#trip"), m = box("#mapcard");
  if (body.dataset.page !== "drive") return { top: 10, left: 10, right: 10, bottom: bar ? bar.height + 28 : 24 };
  const plan = box("#plan"), dock = box("#dock");
  if (m.width < m.height) return { top: plan.bottom + 10, left: 10, right: 10, bottom: m.bottom - (bar ?? dock).top + 24 };
  return { top: 10, left: plan.right + 10, right: dock.left > plan.left ? m.right - dock.left + 10 : 10, bottom: 24 };
}
function aim(moved = true) {
  if (!following) return;
  $("#centre").hidden = true;
  const pad = room(), h = $("#mapcard").clientHeight;
  if (trip.phase === "driving" && here) {
    // The car sits low on the map, so more of the road ahead is visible.
    const free = h - pad.top - pad.bottom;
    map.easeTo({ center: trip.now?.off < 40 ? trip.now.point : here.at, bearing: course, pitch: 50, zoom: 17.2 - Math.min(2, speed / 15) + scale, padding: { ...pad, top: pad.top + free * 0.22 }, duration: 1000, easing: (t) => t });
  } else if (trip.phase === "preview" && moved) {
    const box = new maplibregl.LngLatBounds();
    trip.routes.forEach((r) => r.geometry.coordinates.forEach((c) => box.extend(c)));
    map.setPadding({ top: 0, bottom: 0, left: 0, right: 0 });
    map.fitBounds(box, { padding: Object.fromEntries(Object.entries(pad).map(([k, v]) => [k, v + 30])), bearing: 0, pitch: 0, duration: 700 });
  } else if (here && ["idle", "arrived"].includes(trip.phase)) map.easeTo({ center: here.at, bearing: 0, pitch: 0, padding: pad, ...(moved ? { zoom: 15 } : {}), duration: 600 });
}
new ResizeObserver(() => { map.resize(); aim(); }).observe($("#mapcard"));
// The plan grows and shrinks over the full-screen map.
new ResizeObserver(() => { if (body.dataset.page === "drive") aim(); }).observe($("#plan"));

// ---------- Trip views ----------
const googleMaps = (p, stops = []) => "https://www.google.com/maps/dir/?" + new URLSearchParams({ api: 1, destination: `${p.at[1]},${p.at[0]}`, ...(stops.length ? { waypoints: stops.map((s) => `${s.at[1]},${s.at[0]}`).join("|") } : {}), travelmode: "driving", dir_action: "navigate" });
const arrival = () => time(new Date(Date.now() + trip.now.time * 1000));

function turnTitle(p) {
  if (denied) return "Location is off";
  if (lost()) return "No GPS signal";
  return trip.rerouting ? "New route" : distance(p.toStep);
}
function renderTurn() {
  const p = trip.now, on = trip.phase === "driving" && !!p;
  $("#turn").hidden = $("#strip").hidden = !on;
  if (!on) return;
  for (const box of [$("#turn"), $("#strip")]) {
    setIcon($(".ico", box), p.step.icon);
    $("b", box).textContent = turnTitle(p);
    box.classList.toggle("lost", lost());
    $("span", box).textContent = p.step.text;
  }
  const then = $("#turn small");
  then.hidden = !p.then;
  if (p.then) then.replaceChildren("then", ico(p.then.icon), el("span.one", {}, p.then.text));
  const facts = document.querySelectorAll("#trip .facts span");
  if (facts.length) {
    const minutes = Math.max(1, Math.round(p.time / 60)), [far, unit] = distance(p.left).split(" ");
    const parts = [[arrival(), "arrival"], minutes < 60 ? [minutes, "min"] : [`${Math.floor(minutes / 60)}:${String(minutes % 60).padStart(2, "0")}`, "h"], [far, unit]];
    parts.forEach(([value, name], i) => facts[i].replaceChildren(el("b", {}, value), " ", el("small", {}, name)));
  }
}

const stopList = () => trip.stops.length > 0 && el(".stops", {}, trip.stops.map((s) => el("div", {}, el("i"), el("span.one", {}, s.name), el("button", { ariaLabel: `Remove ${s.name}`, onclick: () => removeStop(s) }, ico("x")))));
const askStop = () => openSearch("Add a stop", addStop);

function renderTrip() {
  const { phase, place } = trip, sheet = $("#sheet"), panel = $("#trip");
  const close = () => round("Close", "x", end);
  const note = (title, detail, ...actions) => [el(".row", {}, el(".name", {}, el("h2.one", {}, title), el("small.two", {}, detail)), ...actions)];
  let content = [];
  if (phase === "idle" && denied) content = note("Location is off", "Allow location for this site in Settings, then reload.");
  if (phase === "loading") content = [...note(place.name, "Finding the way", close()), stopList()];
  if (phase === "failed") content = [...note(place.name, trip.reason, close()), stopList(), el("button.big", { onclick: () => plan(place, trip.stops) }, "Try again")];
  if (phase === "arrived") content = note(place.name, "You have arrived. Your parking spot is saved.", el("button.big", { onclick: end }, "Done"));
  if (phase === "preview") content = [
    el(".row", {}, el(".name", {}, el("h2.one", {}, place.name), el("small.one", {}, place.detail || "")), round("Save this place", "home", () => savePlace(place)), close()),
    stopList(),
    el(".row", {}, trip.routes.slice(0, 2).map((r, i) => el("button.option", { "aria-pressed": i === trip.chosen, onclick: () => { trip.chosen = i; draw(); renderTrip(); } }, el("b.one", {}, duration(r.duration)), el("small.one", {}, distance(r.distance)))),
      el("button.big.go", { onclick: start }, "Go")),
    el(".row", {}, el("button.soft", { style: "flex:1", onclick: askStop }, "Add stop"), el("a.soft", { style: "flex:1", href: googleMaps(place, trip.stops), target: "_blank", rel: "noopener" }, "Google Maps"))];
  sheet.replaceChildren(...content.filter(Boolean));
  sheet.hidden = !content.length;

  panel.hidden = phase !== "driving";
  if (phase !== "driving") panel.classList.remove("open");
  else panel.replaceChildren(
    el(".more", {}, stopList() || "",
      el(".row", {}, round(settings.muted ? "Turn voice on" : "Turn voice off", settings.muted ? "mute" : "voice", toggleVoice), round("Share arrival time", "share", shareArrival),
        el("button.soft", { onclick: askStop }, "Add stop"), el("button.big.stop", { ariaLabel: "End trip", onclick: end }, "End"))),
    el("button.facts", { ariaLabel: "Trip options", onclick: () => { if (body.dataset.page === "dash") return go("drive"); panel.classList.toggle("open"); aim(); } }, el("span"), el("span"), el("span"), ico("more")));

  const spots = ["home", "work"].map((k) => { const p = store.get(k), name = k === "home" ? "Home" : "Work";
    return chip(name, k, "#0a6fe8", () => (p ? choose(p) : openSearch(`Set ${name}`, (x) => { store.set(k, x); renderTrip(); })), p ? `Go to ${name}` : `Set ${name}`); });
  $("#quick").replaceChildren(...spots, ...NEAR.slice(0, 2).map((n) => chip(n.name, n.icon, n.color, () => { openSearch("Search Maps"); lookNear(n); })));
  renderKept(); renderTurn();
}
function shareArrival() {
  if (!trip.now) return;
  const text = `On my way to ${trip.place.name}. I should arrive around ${arrival()}.`;
  if (navigator.share) navigator.share({ text }).catch(() => {}); else navigator.clipboard?.writeText(text).then(() => toast("Copied"), () => {});
}
function savePlace(p) {
  form("Save this place", (close) => ["home", "work"].map((k) => el("button.tile", { onclick: () => { store.set(k, p); close(); renderTrip(); toast(`Saved as ${k}`); } }, ico(k), k === "home" ? "Home" : "Work")));
}

// ---------- Search ----------
// kind: the letter in our own place files. tag: the same thing in OpenStreetMap, for the rest of the world.
const NEAR = [
  { name: "Food", icon: "food", color: "#e8710a", kind: "f", tag: "amenity:restaurant" }, { name: "Fuel", icon: "fuel", color: "#5856d6", kind: "g", tag: "amenity:fuel" },
  { name: "Coffee", icon: "cup", color: "#a2683a", kind: "c", tag: "amenity:cafe" }, { name: "Parking", icon: "park", color: "#0a6fe8", tag: "amenity:parking" },
  { name: "Mosque", icon: "mosque", color: "#1f8f46", kind: "m", tag: "amenity:place_of_worship" }, { name: "Shop", icon: "shop", color: "#c98a00", kind: "s", tag: "shop:convenience" },
  { name: "ATM", icon: "cash", color: "#2e8b57", tag: "amenity:atm" }, { name: "Toilet", icon: "toilet", color: "#6e6e73", tag: "amenity:toilets" }, { name: "Rest area", icon: "park", color: "#3f7f9f", tag: "highway:rest_area" }];
const chip = (name, icon, color, onclick, label = name) => el("button.chip", { ariaLabel: label, onclick }, el("span", { style: `background:${color}` }, ico(icon)), name);

let picked = choose, asked = 0, typing;
function openSearch(title, done = choose) {
  picked = done;
  asked++;
  $("#query").value = ""; $("#query").placeholder = title; $("#query").ariaLabel = title;
  before();
  $("#search").showModal();
  // With places of before to show, the keyboard waits for a tap: in landscape it would cover them.
  if (!$("#results .place")) $("#query").focus(); else $("#query").blur();
}
$("#where").onclick = () => openSearch("Search Maps");
$("#near").replaceChildren(...NEAR.map((n) => chip(n.name, n.icon, n.color, () => lookNear(n))));
$("#query").addEventListener("input", () => {
  clearTimeout(typing);
  const q = $("#query").value.trim();
  if (q.length < 2) { asked++; return before(); }
  typing = setTimeout(() => find(q), 250);
});
$("#query").addEventListener("keydown", (e) => { if (e.key !== "Enter") return; clearTimeout(typing); const q = $("#query").value.trim(); if (q.length > 1) find(q); $("#query").blur(); });

async function photon(path) {
  const r = await fetch("https://photon.komoot.io/" + path, { signal: AbortSignal.timeout(9000) });
  if (!r.ok) throw new Error(r.status);
  return (await r.json()).features.map(({ properties: p, geometry }) => ({ name: p.name || p.street || p.city || "Unnamed place", detail: [...new Set([p.street, p.district, p.city, p.state].filter(Boolean))].filter((x) => x !== p.name).slice(0, 3).join(", "), at: geometry.coordinates }));
}
/** The same place from two sources is shown once. */
const merge = (first, second) => [...first, ...second.filter((p) => !first.some((q) => metres(p.at, q.at) < 200 && q.name.toLowerCase() === p.name.toLowerCase()))];

/** Asks both sources at once. order puts the best first. Once shown, places keep their spot: nothing may move under a finger. */
async function ask(own, open, words, order = (p) => p) {
  const mine = ++asked;
  results([], "Searching");
  let mineFound = [], openFound = [], shown = [], waiting = 2, failed = 0;
  const show = () => {
    if (mine !== asked) return;
    const all = merge(shown, order(merge(mineFound, openFound))).slice(0, 30);
    if (all.length > shown.length) results((shown = all));
    if (all.length) return;
    if (!waiting) results([], failed === 2 ? "Search did not work. Check your internet connection." : `No place found for "${words}"`);
  };
  // Give the slower one a moment, then show what is there.
  setTimeout(() => { if (mineFound.length || openFound.length) show(); }, 1400);
  await Promise.all([
    own.then((p) => (mineFound = p), () => failed++).then(() => { if (!--waiting) show(); }),
    open.then((p) => (openFound = p), () => failed++).then(() => { if (!--waiting) show(); }),
  ]);
}
function find(q) {
  const google = googlePlace(q);
  if (google) { asked++; return results([google]); }
  if (/^https?:/.test(q)) { asked++; return results([], "This link has no place in it. Open it in Safari and copy the long link from the address bar."); }
  const c = q.match(/^\s*(-?\d{1,2}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)\s*$/);
  if (c && Math.abs(c[1]) <= 90 && Math.abs(c[2]) <= 180) { asked++; return results([{ name: `${c[1]}, ${c[2]}`, detail: "Coordinates", at: [Number(c[2]), Number(c[1])] }]); }
  const near = here?.at;
  // OpenStreetMap likes to answer with far places that only sound alike. Keep those that share a word.
  const words = q.toLowerCase().split(/\s+/).filter((w) => w.length > 2);
  const open = photon("api/?" + new URLSearchParams({ q, limit: 10, ...(near ? { lat: near[1], lon: near[0] } : {}) })).then((p) => p.filter((x) => words.every((w) => `${x.name} ${x.detail}`.toLowerCase().includes(w))));
  return ask(findPlaces(q, near), open, q, (p) => rankPlaces(p, q, near));
}
function lookNear({ name, kind, tag }) {
  clearTimeout(typing);
  $("#query").value = ""; $("#query").blur();
  if (!here) { asked++; return results([], "Your position is not known yet."); }
  const open = photon(`reverse?lat=${here.at[1]}&lon=${here.at[0]}&radius=25&limit=15&osm_tag=${tag}`);
  return ask(kind ? findKind(kind, here.at) : Promise.resolve([]), open, name);
}
const same = (a, b) => a.name === b.name && metres(a.at, b.at) < 30;
const favorites = () => store.get("favorites", []);
const isKept = (p) => favorites().some((f) => same(f, p));
function placeRow(p, icon, open, redraw) {
  const kept = isKept(p);
  return el(".place-row", {}, el("button.tile.place", { onclick: () => open(p) }, el("span.badge", { style: kept ? "background:#d9a400" : null }, ico(kept ? "star" : icon)),
    el("div", {}, el("div.one", {}, p.name), p.detail && el("small.one", {}, p.detail)), here && el("small", { style: "flex:none" }, distance(metres(here.at, p.at)))),
  el("button.star", { "aria-pressed": kept, ariaLabel: `${kept ? "Remove" : "Add"} ${p.name} ${kept ? "from" : "to"} favourites`, onclick: () => { store.set("favorites", kept ? favorites().filter((f) => !same(f, p)) : [p, ...favorites()]); renderKept(); redraw(); } }, ico("star")));
}
/** Favourites first, then the last searches. */
function keptRows(open, redraw) {
  const mine = favorites(), recent = store.get("recents", []).filter((p) => !isKept(p));
  return [mine.length > 0 && el("h3", {}, "Favourites"), ...mine.map((p) => placeRow(p, "star", open, redraw)), recent.length > 0 && el("h3", {}, "Recents"), ...recent.map((p) => placeRow(p, "clock", open, redraw))].filter(Boolean);
}
function renderKept() { $("#kept").replaceChildren(...keptRows(choose, () => {})); }
const usePlace = (p) => { asked++; $("#search").close(); picked(p); };
function before() {
  const rows = keptRows(usePlace, before);
  $("#results").replaceChildren(...(rows.length ? rows : [el("p", {}, "Search for a place, a street or a kind of food")])); $("#results").scrollTop = 0;
}
/** Google knows places the other sources lack. Its page cannot hand a place over, but a copied link can. */
const googleRow = (words) => el("a.tile", { href: `https://www.google.com/maps/search/${encodeURIComponent(words)}${here ? `/@${here.at[1].toFixed(4)},${here.at[0].toFixed(4)},14z` : ""}`, target: "_blank", rel: "noopener" }, el("span.badge", {}, ico("pin"), appImage("Google Maps")), el("div", {}, "Search Google Maps", el("small.two", {}, "Then copy the long link from the address bar and paste it here")));
function results(places, empty = "") {
  const words = $("#query").value.trim();
  $("#results").replaceChildren(...(places.length ? places.map((p) => placeRow(p, "pin", usePlace, () => results(places, empty))) : [el("p", {}, empty)]), ...(words.length > 1 && empty !== "Searching" ? [googleRow(words)] : []));
}
for (const d of document.querySelectorAll("dialog")) d.addEventListener("click", (e) => { if (e.target.closest("[data-close]")) d.close(); });

function form(title, content) {
  const d = $("#form"), close = () => d.close();
  d.replaceChildren(el(".row", {}, el("h2", {}, title), round("Close", "x", close)), el(".tiles.scroll", {}, content(close)));
  if (!d.open) d.showModal();
  // Start on the page itself, not with a ring around the close button.
  d.tabIndex = -1; d.focus();
}

// ---------- Phone ----------
const badge = (icon, color) => el("span.badge", { style: `background:${color}` }, ico(icon));
function renderCalls() {
  const people = store.get("people", []);
  $("#calls").replaceChildren(el(".tiles", {},
    people.map((p) => el("a.tile", { href: "tel:" + p.number, ariaLabel: "Call " + p.name }, badge("phone", "#1f9e3a"), el("div", {}, el("div.one", {}, p.name), el("small.one", {}, p.number)))),
    el("button.tile", { onclick: keypad }, badge("apps", "#636366"), "Keypad"),
    el("button.tile", { onclick: addPerson }, badge("plus", "#0a6fe8"), el("div", {}, "Add a person", !people.length && el("small", {}, "One tap to call them"))),
    people.length > 0 && el("button.tile", { onclick: () => form("Remove a person", () => people.map((p, i) => el("button.tile", { onclick: () => { store.set("people", store.get("people", []).filter((_, n) => n !== i)); renderCalls(); $("#form").close(); } }, badge("x", "#d92f27"), p.name))) }, badge("x", "#d92f27"), "Remove a person"),
    el("button.tile", { onclick: handsFree }, badge("voice", "#5856d6"), el("div", {}, "Hands-free calls", el("small", {}, "Answer without touching")))));
}
function addPerson() {
  form("Add a person", (close) => {
    const name = el("input", { placeholder: "Name", ariaLabel: "Name", maxLength: 40, autocomplete: "off" }), number = el("input", { placeholder: "Phone number", ariaLabel: "Phone number", type: "tel", maxLength: 24, autocomplete: "off" });
    return [name, number, el("button.big", { onclick: () => {
      const n = dialable(number.value);
      if (!name.value.trim() || !n) return toast("Fill in a name and a phone number");
      store.set("people", [...store.get("people", []), { name: name.value.trim(), number: n }]); renderCalls(); close(); toast(`${name.value.trim()} added`);
    } }, "Save")];
  });
}
function keypad() {
  form("Keypad", () => {
    const shown = el("input", { type: "tel", ariaLabel: "Number", inputMode: "none", maxLength: 24 });
    return [el(".dial", {}, el(".keysleft", {}, shown,
      el(".row", {}, el("button.soft", { style: "flex:1;font-size:26px", onclick: () => (shown.value += "+") }, "+"), el("button.soft", { style: "flex:1", onclick: () => (shown.value = shown.value.slice(0, -1)) }, "Delete")),
      el("button.big.go", { onclick: () => { const n = dialable(shown.value); n ? location.assign("tel:" + n.replace(/#/g, "%23")) : toast("Type a number first"); } }, "Call")),
      el(".pad", {}, [..."123456789*0#"].map((k) => el("button", { onclick: () => (shown.value += k) }, k))))];
  });
}
function handsFree() {
  form("Hands-free calls", () => [el(".setup", { style: "grid-column:1/-1" },
    el("p", {}, "iOS keeps answering calls to itself, so no app can do it. These three iPhone settings make it work like CarPlay, on top of Shotgun:"),
    el("p", {}, "1. Siri, Announce Calls: Always. Siri says who is calling and you answer by voice."),
    el("p", {}, "2. Apps, Phone, Incoming Calls: Banner. A call shows a small banner and the map stays visible."),
    el("p", {}, "3. Optional: Accessibility, Touch, Call Audio Routing, Auto-Answer Calls. Turn it off again after the drive."))]);
}

// ---------- All apps, sidebar, swiping ----------
// link: opens another app. run: something Shotgun does itself. Safari cannot tell which apps are installed.
const parkingLink = () => { const { at } = store.get("car"); return `https://www.google.com/maps/dir/?api=1&destination=${at[1]},${at[0]}&travelmode=walking`; };
function saveParking() {
  if (!here) return toast("Your position is not known yet.");
  store.set("car", { at: here.at, when: Date.now() }); if (body.dataset.page === "apps") renderApps(); renderSidebar(); toast("Parking spot saved");
}
const APPS = [
  { name: "Spotify", icon: "music", colors: "#3ccf6b,#128a3f", link: "https://open.spotify.com/" }, { name: "Apple Music", icon: "music", colors: "#fb5c74,#e01f35", link: "music://" },
  { name: "SoundCloud", icon: "music", colors: "#ff8a3c,#ff5500", link: "soundcloud://" }, { name: "Google Maps", icon: "pin", colors: "#5aa1ff,#1a66d8", link: "https://maps.google.com/" }, { name: "Waze", icon: "car", colors: "#3cc3e8,#0b84b0", link: "https://waze.com/ul" },
  { name: "Save parking", icon: "park", colors: "#5aa1ff,#0a5fe0", run: saveParking },
  { name: "Find my car", icon: "car", colors: "#ff9f45,#e0620a", link: parkingLink, when: () => store.get("car") },
  { name: "Settings", icon: "gear", colors: "#a5a5aa,#636366", run: () => openSettings() },
  { name: "WhatsApp", icon: "chat", colors: "#4cd97b,#149a54", link: "https://wa.me/" }, { name: "YouTube Music", icon: "play", colors: "#ff5a5a,#cc1420", link: "https://music.youtube.com/" }, { name: "Podcasts", icon: "mic", colors: "#c67bf0,#8540c2", link: "podcasts://" },
  { name: "Messages", icon: "chat", colors: "#6be27a,#1f9e3a", link: "sms:" }, { name: "Telegram", icon: "centre", colors: "#5cc0f0,#1c78b3", link: "tg://" },
  { name: "Gojek", icon: "shop", colors: "#35c759,#007a1a", link: "gojek://" }, { name: "Grab", icon: "food", colors: "#2fc46e,#00753d", link: "grab://" },
  { name: "Edit sidebar", icon: "apps", colors: "#8583f0,#5856d6", run: () => editSidebar() }];
const ICONS = {"Google Maps": "PurpleSource211/v4/9e/4a/4a/9e4a4aa0-eeac-3004-b09e-fc6b62775ec5/Placeholder.mill", "Gojek": "PurpleSource211/v4/9d/c7/68/9dc76894-e42a-e885-6f8f-cd92b19930d1/Placeholder.mill", "Waze": "PurpleSource211/v4/83/d6/6d/83d66d8d-4cef-24cc-9c97-3cda3e959ce4/Placeholder.mill", "SoundCloud": "PurpleSource211/v4/12/8d/81/128d818f-1ded-7b01-9e95-b4ec742d0d5d/Placeholder.mill", "WhatsApp": "PurpleSource221/v4/db/99/22/db9922b0-273b-9935-d56a-a0aee8b0f45d/Placeholder.mill", "Telegram": "PurpleSource221/v4/5d/2a/6e/5d2a6e9c-0cfa-f7ca-4d53-1aa5e8704312/Placeholder.mill", "Podcasts": "PurpleSource211/v4/81/91/d9/8191d9fa-6f44-4a03-3c34-21dcd822741a/Placeholder.mill", "YouTube Music": "PurpleSource221/v4/bd/ea/b8/bdeab817-685b-17bc-7780-ad71436716e3/Placeholder.mill", "Grab": "PurpleSource221/v4/1b/be/c4/1bbec4c7-a081-a6f4-0f07-e29bc77ae45f/Placeholder.mill", "Spotify": "PurpleSource211/v4/20/ff/57/20ff57ac-2e49-bd38-d24a-86fd68e262d9/Placeholder.mill", "Messages": "PurpleSource221/v4/9a/67/f2/9a67f2bc-be6d-6000-a189-660f06626d12/Placeholder.mill", "Apple Music": "PurpleSource221/v4/fb/67/9a/fb679a0e-0a7d-46e2-9090-d9d990e49011/Placeholder.mill"};
/** The real icon, straight from Apple's App Store. It lies over the drawn one, which stays when there is no internet. */
function appImage(name) {
  return ICONS[name] && el("img", { alt: "", src: `https://is1-ssl.mzstatic.com/image/thumb/${ICONS[name]}/200x200Icon.ApSiOS01-75.png`, draggable: false, onerror: (e) => e.target.remove() });
}
const usable = () => APPS.filter((a) => !a.when || a.when());
const PER_PAGE = 8;
const pageCount = () => Math.ceil(usable().length / PER_PAGE);
const launch = (a, tag, ...inside) => (a.run ? el("button" + tag, { onclick: a.run, ariaLabel: a.name }, ...inside) : el("a" + tag, { href: typeof a.link === "function" ? a.link() : a.link, ariaLabel: a.name, draggable: false }, ...inside));

function renderApps() {
  appPage = Math.min(appPage, pageCount() - 1);
  $("#apps").replaceChildren(el(".icons", {}, usable().slice(appPage * PER_PAGE, (appPage + 1) * PER_PAGE).map((a) => launch(a, "", el("span", { style: `background:linear-gradient(${a.colors})` }, ico(a.icon), appImage(a.name)), a.name))));
  renderDots();
}
function renderDots() {
  const page = body.dataset.page, now = page === "dash" ? 0 : appPage + 1;
  $("#dots").hidden = page !== "dash" && page !== "apps";
  $("#dots").replaceChildren(...Array.from({ length: pageCount() + 1 }, (_, i) => el(i === now ? "i.now" : "i")));
}

/** The apps the driver added, under Maps, Music and Phone. The list scrolls when it is longer than the screen. */
function renderSidebar() {
  document.querySelectorAll("#side [data-extra]").forEach((e) => e.remove());
  const chosen = settings.sidebar ?? [];
  $("#side").append(...chosen.map((n) => usable().find((a) => a.name === n)).filter(Boolean).map((a) => { const b = launch(a, "", el("span.app", { style: `background:linear-gradient(${a.colors})` }, ico(a.icon), appImage(a.name))); b.dataset.extra = ""; return b; }));
  sideMore();
}
function sideMore() { const s = $("#side"); s.classList.toggle("more", s.scrollHeight - s.clientHeight - s.scrollTop > 6 || s.scrollWidth - s.clientWidth - s.scrollLeft > 6); }
$("#side").addEventListener("scroll", sideMore, { passive: true });
new ResizeObserver(sideMore).observe($("#side"));
function editSidebar() {
  form("Edit sidebar", () => [el("p.dim", { style: "grid-column:1/-1;padding:0 8px" }, "Maps, Music and Phone always stay. Added apps come below them, in the order you tap."),
    ...APPS.filter((a) => a.name !== "Edit sidebar").map((a) => {
      const mark = el("span", { style: "margin-left:auto;display:grid" }), on = () => (settings.sidebar ?? []).includes(a.name);
      const show = () => { tile.setAttribute("aria-pressed", on()); mark.replaceChildren(ico(on() ? "check" : "plus")); };
      const tile = el("button.tile", { ariaLabel: a.name, onclick: () => { settings.sidebar = on() ? settings.sidebar.filter((n) => n !== a.name) : [...(settings.sidebar ?? []), a.name]; save(); renderSidebar(); show(); } },
        el("span.badge", { style: `border-radius:10px;background:linear-gradient(${a.colors})` }, ico(a.icon), appImage(a.name)), a.name, mark);
      show();
      return tile;
    })]);
}

// The dashboard and the app pages lie side by side. Swipes count on the cards, the map takes its own. From the dashboard both directions lead to the apps.
let pull = null, pulledAt = 0;
const calm = matchMedia("(prefers-reduced-motion: reduce)");
const pulled = () => $(body.dataset.page === "dash" ? "#drive" : "#apps");
function turnPage(step) {
  const from = body.dataset.page;
  if (from === "dash") { appPage = 0; go("apps"); }
  else if (from !== "apps") return;
  else if (appPage + step < 0) go("dash");
  else if (appPage + step >= pageCount()) return;
  else { appPage += step; renderApps(); }
  if (!calm.matches) pulled().animate([{ transform: `translateX(${step * 45}%)`, opacity: 0.2 }, { transform: "none", opacity: 1 }], { duration: 320, easing: "cubic-bezier(.2,.9,.3,1)" });
}
const stage = $("#stage");
stage.addEventListener("pointerdown", (e) => { pull = (body.dataset.page === "apps" || (body.dataset.page === "dash" && e.target.closest("#plan, #playing"))) && e.isPrimary ? { x: e.clientX, y: e.clientY, dx: 0, on: false } : null; });
stage.addEventListener("pointermove", (e) => {
  if (!pull) return;
  pull.dx = e.clientX - pull.x;
  if (!pull.on) {
    if (Math.abs(e.clientY - pull.y) > 12 && Math.abs(e.clientY - pull.y) > Math.abs(pull.dx)) return void (pull = null);
    if (Math.abs(pull.dx) < 12) return;
    pull.on = true;
    stage.setPointerCapture(e.pointerId);
  }
  if (!calm.matches) pulled().style.transform = `translateX(${pull.dx}px)`;
});
function letGo(e) {
  const p = pull;
  pull = null;
  if (!p?.on) return;
  pulledAt = Date.now();
  const page = pulled();
  page.style.transform = "";
  if (e.type === "pointerup" && Math.abs(p.dx) > 50) turnPage(p.dx < 0 ? 1 : -1);
  else if (!calm.matches) page.animate([{ transform: `translateX(${p.dx}px)` }, { transform: "none" }], { duration: 260, easing: "cubic-bezier(.2,.9,.3,1)" });
}
stage.addEventListener("pointerup", letGo); stage.addEventListener("pointercancel", letGo);
// The end of a swipe is no tap on the button under the finger.
stage.addEventListener("click", (e) => { if (Date.now() - pulledAt < 350) { e.preventDefault(); e.stopPropagation(); } }, true);
document.addEventListener("keydown", (e) => { if (!document.querySelector("dialog[open]") && !e.target.matches("input")) { if (e.key === "ArrowRight") turnPage(1); if (e.key === "ArrowLeft") turnPage(-1); } });

function openSettings() {
  form("Settings", (close) => [
    el("button.tile", { onclick: () => { settings.driver = settings.driver === "right" ? "left" : "right"; save(); close(); aim(); } }, badge("car", "#0a6fe8"), el("div", {}, "Driver sits on the " + settings.driver, el("small", {}, "Tap to change the dock side"))),
    el("button.tile", { onclick: () => { const steps = [0, 40, 60, 80, 100]; settings.limit = steps[(steps.indexOf(settings.limit ?? 0) + 1) % steps.length]; save(); showSpeed(); openSettings(); } }, badge("car", "#d92f27"), el("div", {}, settings.limit ? `Warn me above ${settings.limit} km/h` : "No speed warning", el("small", {}, "Tap to change"))),
    el("button.tile", { onclick: editSidebar }, badge("apps", "#5856d6"), el("div", {}, "Edit sidebar", el("small", {}, "Put more apps next to Maps, Music and Phone"))),
    ...["home", "work"].filter((k) => store.get(k)).map((k) => el("button.tile", { onclick: () => { store.set(k, null); renderTrip(); close(); } }, badge(k, "#636366"), el("div", {}, `Forget ${k}`, el("small.one", {}, store.get(k).name)))),
    el("button.tile", { onclick: () => { store.set("recents", null); renderKept(); close(); toast("Recent places cleared"); } }, badge("x", "#636366"), "Clear recent places"),
    store.get("tomtom") && el("button.tile", { onclick: () => { store.set("tomtom", null); showTraffic(); close(); } }, badge("lights", "#636366"), "Remove the traffic key"),
    spotifyLoggedIn() && el("button.tile", { onclick: () => { logOut(); close(); } }, badge("music", "#d92f27"), "Log out of Spotify"),
    el("p.dim", { style: "grid-column:1/-1;padding:8px" }, "Map: OpenFreeMap, OpenMapTiles, OpenStreetMap. Places: Overture Maps Foundation, OpenStreetMap (Photon). Routes: OSRM. Photon and OSRM see the places you look up. Everything else stays on this phone."),
  ]);
}

save(); go("dash"); renderTrip(); renderCalls(); renderSidebar();
startMusic(() => go("music"));
