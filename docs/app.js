import * as maplibregl from "./vendor/maplibre-gl.mjs";
import { Announcer, Glide, Roads, Tracker, dialable, distance, duration, googlePlace, jamsOn, metres, paint, readJams, readWeather, sky, slowness } from "./nav.js";
import { mapStyle } from "./mapstyle.js";
import { canSkip, logOut, openLibrary, skipSong, spotifyLoggedIn, startMusic } from "./music.js";
import { library } from "./library.js";
import { liveLayers, startLive } from "./livepage.js";
import { friends, leaveRank, loadFriends, openRank, recordDrive } from "./rankpage.js";
import { readFriend } from "./triprank.js";
import { findKind, findPlaces, rankPlaces } from "./places.js";
import { $, el, ico, round, setIcon, store, toast } from "./ui.js";

const body = document.body;
const settings = store.get("settings", { driver: "right", muted: false });
const save = () => { store.set("settings", settings); body.dataset.driver = settings.driver; };

// ---------- Pages ----------
let appPage = 0;
let closing = null, moving;
function go(page) {
  closing = null;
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
/** Back to the dashboard: the big page shrinks into its card. The browser moves pictures of both, the map itself stands still. */
function close() {
  const from = body.dataset.page, mine = (closing = {});
  if (!document.startViewTransition || calm.matches) return go("dash");
  body.dataset.leaving = from;
  // Another button may have been faster than the picture.
  const move = document.startViewTransition(() => { if (closing === mine) go("dash"); });
  // A newer one stops this one. That is no error.
  move.ready.catch(() => {});
  moving = move; move.finished.finally(() => { if (moving === move) delete body.dataset.leaving; });
}
$("#open-map").onclick = $("#turn").onclick = () => go("drive");
$("#dock").addEventListener("click", (e) => { const b = e.target.closest("[data-go]"), to = b?.dataset.go; if (!b) return;
  if (to === "apps" && body.dataset.page === "dash") turnTo(1, 1); else if (to === "dash" && body.dataset.page === "apps") turnTo(0, -1); else { turn?.end?.(); if (to === "dash") close(); else go(to); } });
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
const trip = { phase: "idle", place: null, stops: [], routes: [], chosen: 0, reason: "", tracker: null, now: null, request: 0, off: 0, lastReroute: 0, rerouting: false, walk: false, delay: 0, told: {} };
let here = null, speed = 0, course = 0, following = true, denied = false, announcer = new Announcer();

function set(phase, more = {}) { Object.assign(trip, { phase }, more); body.dataset.phase = phase; following = true; draw(); renderTrip(); aim(); }

function choose(place) {
  store.set("recents", [place, ...store.get("recents", []).filter((p) => p.name !== place.name || metres(p.at, place.at) > 30)].slice(0, 12));
  return plan(place, [], false);
}

async function plan(place, stops, walk = trip.walk) {
  const mine = ++trip.request;
  stopTalking();
  // A trip starts where the driver is: on the dashboard, or in Maps when that is open.
  if (!["dash", "drive"].includes(body.dataset.page)) go("dash");
  set("loading", { place, stops, walk, routes: [], chosen: 0, tracker: null, now: null });
  const from = await firstFix();
  if (mine !== trip.request) return;
  // Next to the car there is no way to show.
  if (from && walk && !stops.length && metres(from, place.at) < 25) return set("arrived");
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
  const routes = await Promise.any(trip.walk ? [ask("https://routing.openstreetmap.de/routed-foot/route/v1/foot/", 0)] : [ask("https://router.project-osrm.org/route/v1/driving/", 0), ask("https://routing.openstreetmap.de/routed-car/route/v1/driving/", 2500)])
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
  set("driving", { tracker, off: 0, rerouting: false, delay: 0, told: {} });
  countJams();
  // The player comes back right under the finger that pressed Go. A double tap must not open Music.
  $("#playing").inert = true; setTimeout(() => ($("#playing").inert = false), 700);
  if (here) { follow(); glideOn(); }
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
  // A parked car often stands away from the path.
  if ((p.left < 30 && onRoute) || (trip.walk && !trip.stops.length && metres(here.at, trip.place.at) < 25)) {
    say(`You have arrived at ${trip.place.name}`);
    if (!trip.walk) store.set("car", { at: here.at, when: Date.now() });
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
  follow(); glideOn(); draw(); aim();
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
    here = { at, accuracy: p.coords.accuracy, heading, told: p.coords.speed ?? null, when: Date.now(), standing: p.coords.speed != null && p.coords.speed < 1 };
    if (heading != null) course = heading;
    here.kmh = Math.round(3.6 * (p.coords.speed ?? pace(before, here)));
    if (!before && trip.phase === "idle") { renderTrip(); map.jumpTo({ center: at, zoom: settings.google ? 15 : 16, padding: room() }); }
    if (!before) { loadJams(); watchWeather(); }
    if (!trip.walk) recordDrive({ ...here, told: here.told ?? here.kmh / 3.6 }, course, settings.limit, (text) => { toast(text); say(text); });
    follow(); glideOn(); draw(); aim(false); showSpeed();
  }, (e) => { if (e.code === 1) { denied = true; here = null; renderTrip(); } }, { enableHighAccuracy: true, maximumAge: 1000 });
} else denied = true;

/** Metres per second from two positions, for when the phone gives no speed. A step smaller than the GPS error is standing still. */
const pace = (a, b) => { const step = a ? metres(a.at, b.at) : 0; return step > Math.min(b.accuracy, 15) / 2 ? step / Math.max(0.5, (b.when - a.when) / 1000) : 0; };
function showSpeed() { const off = lost(); $("#speed b").textContent = off ? "--" : here.kmh; $("#speed").classList.toggle("fast", !off && settings.limit > 0 && here.kmh > settings.limit); }

/** Old positions must not look like live guidance. Standing still, the last one stays true for a while. */
const lost = () => denied || !here || Date.now() - here.when > (here.standing ? 60000 : 10000);
setInterval(() => { showSpeed(); if (trip.phase === "driving") renderTurn(); }, 2000);

// ---------- Weather ----------
// Open-Meteo: free without a key for pages like this one, as long as its name with a link stands next to the numbers.
let forecast = null, asking = false;
/** A new forecast every 15 minutes or 10 km, a failed one is tried again soon. After half an hour without one, none is shown. */
async function watchWeather() {
  if (forecast && Date.now() - forecast.when > 1800000) $("#weather").hidden = true;
  if (!here || asking || document.hidden || (forecast && Date.now() - forecast.when < 900000 && metres(forecast.at, here.at) < 10000)) return;
  asking = true;
  try {
    // Two decimals, about a kilometre: enough for the weather, and nobody learns the address.
    const at = here.at, spot = { latitude: at[1].toFixed(2), longitude: at[0].toFixed(2) }, hourly = "temperature_2m,weather_code,is_day";
    const reply = await fetch("https://api.open-meteo.com/v1/forecast?" + new URLSearchParams({ ...spot, current: hourly, hourly: hourly + ",precipitation_probability", forecast_hours: 4, timeformat: "unixtime" }), { signal: AbortSignal.timeout(15000), referrerPolicy: "no-referrer" });
    const w = reply.ok && readWeather(await reply.json(), Date.now() / 1000);
    if (w) { forecast = { when: Date.now(), at }; showWeather(w); }
  } catch {} finally { asking = false; }
}
function showWeather({ now, next, rain }) {
  const row = (s) => el("div", {}, ico(sky(s)[1]), `${s.degrees}°`), say = (s) => `${sky(s)[0]}, ${s.degrees} degrees`;
  $("#weather").replaceChildren(
    el("div", { role: "img", ariaLabel: `Weather now: ${say(now)}. Next hour: ${say(next)}${rain == null ? "" : `, ${rain} percent chance of rain`}` }, row(now), el("p", {}, "Next hour"), row(next), rain >= 10 && el("span", {}, `${rain}% rain`)),
    el("a", { href: "https://open-meteo.com/", target: "_blank", rel: "noopener", ariaLabel: "Weather data by Open-Meteo.com", "data-extra": "" }, "Open-Meteo"));
  $("#weather").hidden = false;
}
setInterval(watchWeather, 20000);
document.addEventListener("visibilitychange", watchWeather);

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
// HERE gives 30,000 of these pictures a month for free (its price list, 2026-12-24). Stop before that.
const HERE = "https://traffic.maps.hereapi.com/", HERE_LIMIT = 28000, TOMTOM = "https://api.tomtom.com/", TOMTOM_KEYS = ["tomtom", "tomtom2"];
const usedBy = (id) => { const c = store.get(id + "Used"), month = new Date().toISOString().slice(0, 7); return c?.month === month ? c : { month, n: 0 }; };
const hereUsed = () => usedBy("here"), count = (id) => { const c = usedBy(id); c.n++; store.set(id + "Used", c); };
const map = new maplibregl.Map({ container: "map", style: { version: 8, sources: {}, layers: [] }, center: store.get("recents", [])[0]?.at ?? [112.7378, -7.2575], zoom: 11, attributionControl: false, pitchWithRotate: false, transformRequest: (url) => { if (url.startsWith(HERE)) count("here"); else if (url.startsWith(TOMTOM)) count(TOMTOM_KEYS.find((id) => url.endsWith("key=" + encodeURIComponent(store.get(id)))) ?? "tomtom"); return { url }; } });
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
/** The colours of the traffic, like Google's: flowing, slow, jam, standing. */
const SLOW = ["#1acc7a", "#ffc733", "#f24538", "#9e1717"];
const line = (coords) => ({ type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: coords } });
map.on("style.load", () => {
  if (map.getSource("route") || !map.getSource("openmaptiles")) return;
  const smooth = { "line-join": "round", "line-cap": "round" };
  const labels = firstLabel();
  const wide = (n) => ["interpolate", ["linear"], ["zoom"], 10, n * 0.55, 17, n * 1.5];
  liveLayers(labels);
  for (const [id, color, width] of [["other", night ? "#6b7385" : "#9db7d6", 7], ["edge", "#0a4fae", 12], ["route", ["match", ["get", "level"], 1, SLOW[1], 2, SLOW[2], 3, SLOW[3], "#1e8bff"], 8.5]]) {
    map.addSource(id, { type: "geojson", data: line([]) });
    map.addLayer({ id, type: "line", source: id, layout: smooth, paint: { "line-color": color, "line-width": wide(width) }, ...(id === "route" ? { filter: ["!=", ["get", "level"], 4] } : {}) }, labels);
  }
  // A closed part of the route is a dashed line.
  const shut = { type: "line", filter: ["==", ["get", "level"], 4], paint: { "line-color": "#fff", "line-width": wide(6), "line-dasharray": [0.5, 1.5] } };
  map.addLayer({ id: "shut", source: "route", ...shut }, labels);
  map.addSource("near", { type: "geojson", data: { type: "FeatureCollection", features: [] } });
  map.addLayer({ id: "near-edge", type: "line", source: "near", layout: { "line-join": "round" }, paint: { "line-color": "#0a4fae", "line-width": wide(12) } }, labels);
  map.addLayer({ id: "near", type: "line", source: "near", layout: smooth, paint: { "line-color": map.getPaintProperty("route", "line-color"), "line-width": wide(8.5) }, filter: ["!=", ["get", "level"], 4] }, labels);
  map.addLayer({ id: "near-shut", source: "near", ...shut }, labels);
  showTraffic();
  dressGoogle();
  draw();
});
// A finger on the map stops the following until the driver asks for it again.
for (const e of ["dragstart", "rotatestart", "pitchstart", "zoomstart"]) map.on(e, (x) => { if (x.originalEvent) { following = false; movedAt = Date.now(); $("#centre").hidden = false; } });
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
setInterval(() => { if (!following && !holding && trip.phase === "driving" && Date.now() - movedAt > 15000) { following = true; aim(); } }, 1000);

// ---------- Traffic ----------
// Live traffic is not free without an account anywhere. TomTom needs only an email address, HERE also a payment card.
const HERE_KEY = "here", hereWorks = () => !!store.get(HERE_KEY) && hereUsed().n < HERE_LIMIT;
/** The TomTom key in use: the first, and the second while TomTom refuses the first. That one gets another try after ten minutes. */
const stopped = {}, tomtomKeys = () => TOMTOM_KEYS.filter((id) => store.get(id));
const tomtom = () => tomtomKeys().find((id) => !(Date.now() - stopped[id] < 600000)) ?? tomtomKeys()[0];
const hasTraffic = () => !!tomtom() || hereWorks();
function trafficTiles() {
  const here = store.get(HERE_KEY), key = store.get(tomtom());
  if (hereWorks()) return { flow: { tileSize: 512, minzoom: 8, tiles: [`${HERE}v3/flow/mc/{z}/{x}/{y}/png8?apiKey=${encodeURIComponent(here)}`] } };
  if (!key) return {};
  // Of TomTom's two maps, Orbis knows more roads: 45 km instead of 26 in one square of Citraland (2026-12-24).
  const k = encodeURIComponent(key), base = TOMTOM;
  return { flow: { type: "vector", maxzoom: 14, tiles: [`${base}maps/orbis/traffic/flow/vector/tile/{z}/{x}/{y}?apiVersion=2&key=${k}`] }, incidents: { tileSize: 256, tiles: [`${base}traffic/map/4/tile/incidents/s3/{z}/{x}/{y}.png?key=${k}`] } };
}
/** Under the route: that takes the colours of its own traffic. HERE only sends pictures, so with HERE the route stays blue. */
function showTraffic(before = map.getLayer("other") ? "other" : firstLabel()) {
  const on = hasTraffic() && settings.traffic !== false, tiles = on ? trafficTiles() : {};
  showChoice();
  // On Google's map only the line of the route takes our colours. The roads are loaded for it, but not drawn.
  if (settings.google) for (const id in tiles) if (tiles[id].type !== "vector") delete tiles[id];
  $("#here").hidden = !(on && !settings.google && hereWorks());
  $("#here").textContent = `© ${new Date().getFullYear()} HERE `;
  for (const id of ["flow", "incidents"]) {
    if (map.getLayer(id)) map.removeLayer(id);
    if (map.getSource(id)) map.removeSource(id);
    if (!tiles[id] || !map.getSource("route")) continue;
    map.addSource(id, { type: "raster", maxzoom: 20, ...tiles[id] });
    if (tiles[id].type === "vector") map.addLayer({ id, type: "line", source: id, "source-layer": "Traffic flow", filter: ["has", "relative_speed"], layout: { "line-join": "round", "line-cap": "round" },
      paint: { "line-width": ["interpolate", ["linear"], ["zoom"], 10, 1.5, 17, 5], "line-opacity": settings.google ? 0 : 1, "line-color": ["step", ["get", "relative_speed"], SLOW[3], 0.25, SLOW[2], 0.5, SLOW[1], 0.8, SLOW[0]] } }, before);
    else map.addLayer({ id, type: "raster", source: id }, before);
  }
  if (tiles.flow?.type !== "vector" && !roads.empty) { roads = new Roads(); draw(); }
}
let roads = new Roads(), reading;
/** The squares on the screen have arrived: read their roads for the colours of the route. Until new ones are there the old ones stay. */
map.on("sourcedata", (e) => {
  if (e.sourceId !== "flow" || !e.isSourceLoaded || map.getSource("flow")?.type !== "vector") return;
  clearTimeout(reading);
  reading = setTimeout(() => {
    if (map.getSource("flow")?.type !== "vector" || !map.isSourceLoaded("flow")) return;
    roads = new Roads(map.querySourceFeatures("flow", { sourceLayer: "Traffic flow" }).flatMap(({ properties: p, geometry: g }) =>
      (g.type === "MultiLineString" ? g.coordinates : g.type === "LineString" ? [g.coordinates] : []).map((points) => ({ level: slowness(p.relative_speed, p.road_closure), points }))));
    draw();
  }, 250);
});
let jams = [], jamRoads = new Roads();
/** Jams and closed roads around the car, with the time they cost. Only TomTom lists them for a web page. */
async function loadJams() {
  const id = tomtom();
  if (!here || !id || settings.traffic === false) { if (jams.length) { jams = []; jamRoads = new Roads(); countJams(); draw(); } return; }
  const [x, y] = here.at, q = new URLSearchParams({ key: store.get(id), bbox: [x - 0.2, y - 0.2, x + 0.2, y + 0.2].map((n) => n.toFixed(4)).join(), fields: "{incidents{type,geometry{type,coordinates},properties{iconCategory,magnitudeOfDelay,delay}}}", language: "en-GB", timeValidityFilter: "present" });
  // No signal: the last jams stay until the next look.
  const reply = await fetch(`${TOMTOM}traffic/services/5/incidentDetails?${q}`, { signal: AbortSignal.timeout(15000) }).then((r) => (r.ok ? r.json() : null)).catch(() => null);
  if (!reply) return;
  jams = readJams(reply); jamRoads = new Roads(jams);
  countJams(); draw();
}
/** What the jams on the rest of the way cost. The first long one and a closed road are told once per trip. */
function countJams() {
  if (trip.phase !== "driving" || !trip.tracker) return;
  const on = trip.walk ? [] : jamsOn(trip.tracker.ahead(), jams), delay = on.reduce((n, j) => n + j.delay, 0);
  trip.delay = delay;
  const tell = (key, text) => { if (!trip.told[key]) { trip.told[key] = true; toast(text, 9000); say(text); } };
  if (on.some((j) => j.level === 4)) tell("closed", "A road on your route is closed");
  else if (delay >= 300) tell("jam", `Traffic jam ahead, about ${Math.floor(delay / 60)} minutes slower`);
  renderTurn();
}
setInterval(countJams, 10000);
// The tiles keep changing: get new ones every two minutes while someone is looking.
setInterval(() => { if (!document.hidden && ["dash", "drive"].includes(body.dataset.page) && hasTraffic() && settings.traffic !== false) { showTraffic(); loadJams(); } }, 120000);
let hereWarned = false;
map.on("error", (e) => {
  if (!["flow", "incidents"].includes(e.sourceId)) return;
  const refused = [401, 403].includes(e.error?.status), here = hereWorks();
  if (!here && tomtomKeys().length === 2) {
    // Refused can also mean that the free amount is used up, so both keys stay. Late answers for the old key do not count.
    const id = tomtom();
    if (![401, 403, 429].includes(e.error?.status) || !e.error.url?.endsWith("key=" + encodeURIComponent(store.get(id)))) return;
    stopped[id] = Date.now();
    if (tomtom() !== id && !(Date.now() - stopped[tomtom()] < 600000)) { showTraffic(); toast(`TomTom key ${TOMTOM_KEYS.indexOf(id) + 1} is refused. The other one takes over.`); }
    return;
  }
  const only = here ? HERE_KEY : tomtom();
  if (refused && only) { store.set(only, null); showTraffic(); toast(`${here ? "HERE" : "TomTom"} did not accept that key`); }
  // A browser may hide why HERE refused, so it can also be the connection. Keep the key.
  else if (here && navigator.onLine && !hereWarned) { hereWarned = true; toast("HERE's traffic did not load. Check the key in Settings."); }
});
/** Google's picture of the route brings its own traffic, also without a key. */
const googleTraffic = () => settings.google && trip.phase === "preview";
function askTraffic(change = false) {
  if ((hasTraffic() || googleTraffic()) && change !== true) { settings.traffic = settings.traffic === false; save(); showTraffic(); loadJams(); return; }
  const centre = map.getCenter();
  form("Live traffic", (close) => {
    const entry = (name, id) => {
      const key = el("input", { placeholder: `${name} key`, ariaLabel: `${name} key`, autocomplete: "off", spellcheck: false, maxLength: 64 });
      return el(".row", {}, key, el("button.big", { ariaLabel: `Save ${name} key`, onclick: () => {
        const k = key.value.trim();
        if (!/^[\w-]{16,64}$/.test(k)) return toast(`That does not look like a ${name} key`);
        if (TOMTOM_KEYS.some((other) => other !== id && id !== HERE_KEY && store.get(other) === k)) return toast("That key is already saved");
        if (id !== HERE_KEY && store.get(id) !== k) store.set(id + "Used", null);
        delete stopped[id]; store.set(id, k); hereWarned = false; settings.traffic = true; save(); showTraffic(); loadJams(); close();
      } }, "Save"));
    };
    const usage = (id) => store.get(id) ? el("p", {}, `Key ${TOMTOM_KEYS.indexOf(id) + 1}: ${usedBy(id).n.toLocaleString("en")} map pictures used this month. ${Date.now() - stopped[id] < 600000 ? "TomTom refuses it now." : tomtom() === id && !hereWorks() ? "In use now." : "Waiting."}`) : "";
    const link = (href, text) => el("a", { href, target: "_blank", rel: "noopener", style: "color:var(--blue)" }, text);
    return [el(".setup", { style: "grid-column:1/-1" },
      el("p", {}, "See the traffic right now, without any setup:"),
      el("a.big", { href: `https://www.google.com/maps/@?api=1&map_action=map&center=${centre.lat.toFixed(5)},${centre.lng.toFixed(5)}&zoom=14&layer=traffic`, target: "_blank", rel: "noopener", onclick: close }, "Open traffic in Google Maps"),
      el("p", {}, "To see it on this map, paste your own key. It stays on this phone. ", link("https://developer.tomtom.com/user/register", "TomTom"), " needs no payment card."),
      entry("TomTom", "tomtom"), usage("tomtom"), entry("Second TomTom", "tomtom2"), usage("tomtom2"),
      el("p", {}, link("https://platform.here.com/sign-up", "HERE"), ` asks for a credit card when you sign up. 30,000 map pictures a month are free, Shotgun stops at ${HERE_LIMIT.toLocaleString("en")}. With both keys, HERE is used.`),
      entry("HERE", HERE_KEY))];
  });
}

const NONE = [];
const me = new maplibregl.Marker({ element: el(".me"), subpixelPositioning: true }), goal = new maplibregl.Marker({ color: "#e5352d", subpixelPositioning: true });
const carMark = new maplibregl.Marker({ element: el(".pin", {}, ico("drive")), rotationAlignment: "map", pitchAlignment: "viewport", subpixelPositioning: true });
const roadSign = new maplibregl.Marker({ element: el(".road"), anchor: "top", subpixelPositioning: true });
let stopMarks = [], markedStops = NONE;
startLive({ friends, map, Marker: maplibregl.Marker, trip, say, choose, here: () => here, reload: loadFriends, home: () => store.get("home")?.at ?? null,
  show: (at) => { go("drive"); following = false; movedAt = Date.now(); $("#centre").hidden = false; map.easeTo({ center: at, zoom: 15, padding: room(), duration: 700 }); } });
let ahead = { tracker: null, joint: 0, line: NONE };
/** The chosen route. On the way only what is still to come, from beyond every place the car can be drawn at before the next position.
    The piece from the car to there is drawn in every frame, so no road sticks out behind it. */
function roadAhead() {
  const t = trip.tracker;
  if (trip.phase !== "driving" || !t) return trip.routes[trip.chosen]?.geometry.coordinates ?? NONE;
  const least = t.along + Math.max(speed, 20) * 1.5 + 8;
  if (ahead.tracker !== t || ahead.joint < least || ahead.joint > least + 30) ahead = { tracker: t, joint: least + 12, line: t.ahead(least + 12) };
  return ahead.line;
}
function draw() {
  if (map.getSource("route")) {
    const route = roadAhead(), other = trip.phase === "preview" ? trip.routes[trip.chosen ? 0 : 1]?.geometry.coordinates ?? NONE : NONE;
    const source = map.getSource("route");
    if (source.shown !== route || source.roads !== roads || source.jams !== jamRoads || map.getSource("other").shown !== other) {
      map.getSource("other").setData(line(other)); map.getSource("edge").setData(line(route));
      source.setData({ type: "FeatureCollection", features: (trip.walk ? [{ level: 0, line: route }] : paint(route, roads, jamRoads)).map((p) => ({ ...line(p.line), properties: { level: p.level } })) });
      source.shown = route; source.roads = roads; source.jams = jamRoads; map.getSource("other").shown = other;
    }
  }
  drawNear();
  if (markedStops !== trip.stops) {
    markedStops = trip.stops;
    stopMarks.forEach((m) => m.remove());
    stopMarks = trip.stops.map((s) => new maplibregl.Marker({ element: el(".stop-mark"), subpixelPositioning: true }).setLngLat(s.at).addTo(map));
  }
  trip.place ? goal.setLngLat(trip.place.at).addTo(map) : goal.remove();
  const driving = trip.phase === "driving";
  const spot = driving && trip.now?.off < 40 ? trip.now.point : here?.at;
  const road = driving && trip.now?.off < 40 ? trip.now.road : "";
  if (road && spot) { roadSign.getElement().textContent = road; roadSign.setLngLat(spot).addTo(map); } else roadSign.remove();
  if (!spot) { me.remove(); carMark.remove(); return; }
  (driving ? me : carMark).remove();
  (driving ? carMark.setRotation(glide.course) : me).setLngLat(glide.at ?? spot).addTo(map);
  roll();
}
function drawNear() {
  const source = map.getSource("near"), t = trip.phase === "driving" ? trip.tracker : null;
  if (!source || (!t && !source.shown)) return;
  const line = t ? t.ahead(glide.driven ?? t.along, ahead.joint) : NONE;
  source.shown = line.length > 1;
  source.setData({ type: "FeatureCollection", features: source.shown ? (trip.walk ? [{ level: 0, line }] : paint(line, roads, jamRoads)).map((p) => ({ type: "Feature", properties: { level: p.level }, geometry: { type: "LineString", coordinates: p.line } })) : [] });
}
/** Between two positions the car drives on in every frame, and the map with it. */
const glide = new Glide();
let rolling = 0, holding = null, view = null, space = null;
const seconds = () => performance.now() / 1000;
function glideOn() {
  const p = trip.phase === "driving" && trip.now?.off < 40 ? trip.now : null;
  glide.fix({ at: p?.point ?? here.at, tracker: p && trip.tracker, along: trip.tracker?.along, speed: here.told, course }, seconds());
}
function roll() { rolling ||= requestAnimationFrame(frame); }
function frame() {
  rolling = 0;
  const now = seconds(), dt = Math.min(0.1, now - (frame.last ?? now));
  frame.last = now;
  if (!["dash", "drive"].includes(body.dataset.page)) return;
  glide.frame(now);
  if (!glide.at) return;
  const driving = trip.phase === "driving";
  (driving ? carMark.setRotation(glide.course) : me).setLngLat(glide.at);
  drawNear();
  if (roadSign.getElement().isConnected) roadSign.setLngLat(glide.at);
  const settled = !driving || !following || holding || steer(dt);
  if (!glide.resting || !settled) roll(); else frame.last = undefined;
}
/** Moves the map with the car. What still differs from the wanted view shrinks a little in every frame. True when nothing is left. */
function steer(dt) {
  const google = settings.google, pad = space, free = $("#mapcard").clientHeight - pad.top - pad.bottom, c = map.getCenter(), was = map.getPadding();
  view ??= { off: [c.lng - glide.at[0], c.lat - glide.at[1]], bearing: map.getBearing(), pitch: map.getPitch(), zoom: map.getZoom(), pad: { top: was.top ?? 0, bottom: was.bottom ?? 0, left: was.left ?? 0, right: was.right ?? 0 } };
  // The car sits low on the map, so more of the road ahead is visible.
  const want = google ? { bearing: 0, pitch: 0, zoom: 15.2 + scale, pad } : { bearing: glide.course, pitch: 50, zoom: 17.8 - Math.min(2, speed / 15) + scale, pad: { ...pad, top: pad.top + free * 0.22 } };
  const near = 1 - Math.exp(-dt / 0.3), to = (a, b, n = near) => a + (b - a) * n, turn = (want.bearing - view.bearing + 540) % 360 - 180;
  view.off = view.off.map((v) => to(v, 0)); view.bearing += turn * near; view.pitch = to(view.pitch, want.pitch); view.zoom = to(view.zoom, want.zoom);
  for (const side in view.pad) view.pad[side] = to(view.pad[side], want.pad[side]);
  map.jumpTo({ center: [glide.at[0] + view.off[0], glide.at[1] + view.off[1]], bearing: view.bearing, pitch: view.pitch, zoom: view.zoom, padding: view.pad });
  return Math.abs(view.zoom - want.zoom) < 0.002 && Math.abs(turn) < 0.2 && Math.abs(view.pitch - want.pitch) < 0.1 && Math.hypot(...view.off) < 1e-6 && Object.keys(view.pad).every((side) => Math.abs(view.pad[side] - want.pad[side]) < 0.5);
}
// Under a finger the map waits. A tap lets it go on, a drag stops the following. Seen here and not only by the map, which
// notices a drag in its next picture: on a slow phone a quick one is over by then.
const stopFollowing = () => { if (following && trip.phase === "driving") { following = false; movedAt = Date.now(); $("#centre").hidden = false; } };
$("#map").addEventListener("pointerdown", (e) => { holding = [e.clientX, e.clientY]; }, { capture: true, passive: true });
$("#map").addEventListener("wheel", stopFollowing, { capture: true, passive: true });
window.addEventListener("pointermove", (e) => { if (holding && Math.hypot(e.clientX - holding[0], e.clientY - holding[1]) > 6) stopFollowing(); }, { capture: true, passive: true });
for (const e of ["pointerup", "pointercancel"]) window.addEventListener(e, () => { if (holding) { holding = null; view = null; roll(); } }, true);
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
  const pad = room();
  if (trip.phase === "driving" && here) {
    space = pad;
    if (moved) view = null;
    roll();
  } else if (trip.phase === "preview" && moved) {
    const box = new maplibregl.LngLatBounds();
    trip.routes.forEach((r) => r.geometry.coordinates.forEach((c) => box.extend(c)));
    map.setPadding({ top: 0, bottom: 0, left: 0, right: 0 });
    map.fitBounds(box, { padding: Object.fromEntries(Object.entries(pad).map(([k, v]) => [k, v + 30])), bearing: 0, pitch: 0, duration: 700 });
  } else if (here && ["idle", "arrived"].includes(trip.phase)) map.easeTo({ center: here.at, bearing: 0, pitch: 0, padding: pad, ...(moved ? { zoom: settings.google ? 15 : 16 } : {}), duration: 600 });
}
new ResizeObserver(() => { map.resize(); aim(); }).observe($("#mapcard"));
// The plan grows and shrinks over the full-screen map.
new ResizeObserver(() => { if (body.dataset.page === "drive") aim(); }).observe($("#plan"));

// ---------- Google's map ----------
// Google's free frame shows any spot, but cannot be steered and takes a second to load. So our own map stays the camera, without its
// roads: fingers, route and car are its business. Under it lies Google's picture, larger than the screen, moved in the same frame.
// Before its edge comes near, the next one loads behind it.
const pictures = $("#google"), choice = $("#choice");
let picture = null, coming = null, old = null;
const OURS = ["trail-glow", "trail", "other", "edge", "route", "shut", "near-edge", "near", "near-shut", "flow"];
function useGoogle(on) {
  if (settings.google === on) return;
  settings.google = on; save(); scale = 0;
  if (map.getSource("route")) { showTraffic(); dressGoogle(); draw(); }
  following = true; aim();
}
function dressGoogle() {
  const on = !!settings.google;
  body.toggleAttribute("data-google", on);
  $("#which").children[0].setAttribute("aria-pressed", !on); $("#which").children[1].setAttribute("aria-pressed", on);
  pictures.hidden = $("#credit-google").hidden = !on; $("#credit").hidden = on;
  $("#credit-google").textContent = `Google Maps, map data ©${new Date().getFullYear()} Google`;
  for (const l of map.getStyle().layers) if (!OURS.includes(l.id)) map.setLayoutProperty(l.id, "visibility", on ? "none" : "visible");
  // Google's picture has north up and lies flat.
  for (const g of [map.dragRotate, map.touchPitch]) on ? g.disable() : g.enable();
  on ? map.touchZoomRotate.disableRotation() : map.touchZoomRotate.enableRotation();
  if (on) { map.jumpTo({ bearing: 0, pitch: 0 }); followGoogle(); } else { pictures.replaceChildren(); picture = coming = old = null; }
  showChoice();
}
const googleZoom = () => map.getZoom() + 1;
function put(p) {
  const at = map.project(p.at);
  p.el.style.transform = `translate(${at.x - p.w / 2}px, ${at.y - p.h / 2}px) scale(${2 ** (googleZoom() - p.zoom)})`;
}
function followGoogle() {
  if (!settings.google || !["dash", "drive"].includes(body.dataset.page)) return;
  if (old) put(old);
  if (picture) put(picture);
  if (coming) return void put(coming);
  const w = pictures.clientWidth, h = pictures.clientHeight, zoom = Math.max(3, Math.min(20, Math.round(googleZoom())));
  if (!w || !h) return;
  if (picture) {
    const at = map.project(picture.at), grow = 2 ** (googleZoom() - picture.zoom);
    // Google's own buttons stand at the edge of the picture. They stay outside.
    const spare = (size, whole) => (whole * grow - size) / 2 - 70 * grow;
    if (Math.abs(googleZoom() - picture.zoom) < 0.6 && Math.abs(at.x - w / 2) < spare(w, picture.w) && Math.abs(at.y - h / 2) < spare(h, picture.h)) return;
  }
  const c = map.unproject([w / 2, h / 2]), next = { at: [c.lng, c.lat], zoom, w: Math.round(w * 1.7 + 160), h: Math.round(h * 1.8 + 160) };
  next.el = el("iframe", { title: "Google Maps", tabIndex: -1, src: `https://maps.google.com/maps?ll=${c.lat.toFixed(6)},${c.lng.toFixed(6)}&z=${zoom}&output=embed`, style: `width:${next.w}px;height:${next.h}px;opacity:0` });
  coming = next; pictures.append(next.el); put(next);
  const ready = () => {
    if (coming !== next) return;
    old?.el.remove(); old = picture;
    picture = next; coming = null; next.el.style.opacity = 1;
    // It moves along until the new one covers it.
    const gone = old;
    setTimeout(() => { gone?.el.remove(); if (old === gone) old = null; }, 350);
    followGoogle();
  };
  // Loaded is not drawn: its squares need a moment more.
  next.el.onload = () => setTimeout(ready, 700);
  // A picture that never comes must not block the next one.
  setTimeout(() => { if (coming === next) { next.el.remove(); coming = null; } }, 12000);
}
map.on("render", followGoogle);
/** While a route is chosen: Google's own route, with the traffic of now on it. */
function showChoice() {
  const on = settings.google && trip.phase === "preview" && here, src = on ? `https://maps.google.com/maps?saddr=${[...here.at].reverse().map((n) => n.toFixed(6))}&daddr=${[...trip.stops, trip.place].map((p) => [...p.at].reverse().map((n) => n.toFixed(6))).join("+to:")}&dirflg=${trip.walk ? "w" : "d"}${settings.traffic === false ? "" : "&layer=t"}&output=embed` : "";
  $("#traffic").setAttribute("aria-pressed", settings.traffic !== false && (hasTraffic() || !!on));
  if (choice.dataset.src === src) return;
  choice.dataset.src = src; choice.hidden = !on; choice.classList.remove("ready");
  choice.replaceChildren(...(on ? [el("iframe", { title: "Google's route with traffic", src, onload: () => setTimeout(() => choice.dataset.src === src && choice.classList.add("ready"), 900) })] : []));
}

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
  document.body.toggleAttribute("data-near", on && !trip.walk && !trip.rerouting && !lost() && p.toStep <= 100);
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
    const parts = [[arrival(), "arrival"], minutes < 60 ? [minutes, "min"] : [`${Math.floor(minutes / 60)}:${String(minutes % 60).padStart(2, "0")}`, "h"], [`+${Math.floor(trip.delay / 60)}`, "min jams"], [far, unit]];
    parts.forEach(([value, name], i) => facts[i].replaceChildren(el("b", {}, value), " ", el("small", {}, name)));
    facts[2].hidden = !(trip.delay >= 60);
  }
}

const stopList = () => trip.stops.length > 0 && el(".stops", {}, trip.stops.map((s) => el("div", {}, el("i"), el("span.one", {}, s.name), el("button", { ariaLabel: `Remove ${s.name}`, onclick: () => removeStop(s) }, ico("x")))));
const askStop = () => openSearch("Add a stop", addStop);

function renderTrip() {
  const { phase, place } = trip, sheet = $("#sheet"), panel = $("#trip");
  showChoice();
  const close = () => round("Close", "x", end);
  const note = (title, detail, ...actions) => [el(".row", {}, el(".name", {}, el("h2.one", {}, title), el("small.two", {}, detail)), ...actions)];
  let content = [];
  if (phase === "idle" && denied) content = note("Location is off", "Allow location for this site in Settings, then reload.");
  if (phase === "loading") content = [...note(place.name, "Finding the way", close()), stopList()];
  if (phase === "failed") content = [...note(place.name, trip.reason, close()), stopList(), el("button.big", { onclick: () => plan(place, trip.stops) }, "Try again")];
  if (phase === "arrived") content = note(place.name, trip.walk ? "Your car is here." : "You have arrived. Your parking spot is saved.", el("button.big", { onclick: end }, "Done"));
  if (phase === "preview") content = [
    el(".row", {}, el(".name", {}, el("h2.one", {}, place.name), el("small.one", {}, place.detail || "")), round("Save this place", "star", () => savePlace(place)), close()),
    stopList(),
    el(".row", {}, trip.routes.slice(0, 2).map((r, i) => el("button.option", { "aria-pressed": i === trip.chosen, onclick: () => { trip.chosen = i; draw(); renderTrip(); } }, el("b.one", {}, duration(r.duration)), el("small.one", {}, distance(r.distance)))),
      el("button.big.go", { onclick: start }, "Go")),
    el(".row", {}, el("button.soft", { style: "flex:1", onclick: askStop }, "Add stop"), el("button.soft", { style: "flex:1", onclick: () => { useGoogle(true); start(); } }, "Go with Google"))];
  sheet.replaceChildren(...content.filter(Boolean));
  sheet.hidden = !content.length;

  panel.hidden = phase !== "driving";
  if (phase !== "driving") panel.classList.remove("open");
  else panel.replaceChildren(
    el(".more", {}, stopList() || "",
      el(".row", {}, round(settings.muted ? "Turn voice on" : "Turn voice off", settings.muted ? "mute" : "voice", toggleVoice), round("Share arrival time", "share", shareArrival),
        el("button.soft", { onclick: askStop }, "Add stop"), el("button.big.stop", { ariaLabel: "End trip", onclick: end }, "End"))),
    el("button.facts", { ariaLabel: "Trip options", onclick: () => { if (body.dataset.page === "dash") return go("drive"); panel.classList.toggle("open"); aim(); } }, el("span"), el("span"), el("span.jams", { hidden: true }), el("span"), ico("more")));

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
  form("Save this place", (close) => ["home", "work"].map((k) => el("button.tile", { onclick: () => { store.set(k, p); close(); renderTrip(); toast(`Saved as ${k}`); } }, ico(k), k === "home" ? "Home" : "Work")).concat(
    el("button.tile", { onclick: () => { store.set("favorites", isKept(p) ? favorites().filter((f) => !same(f, p)) : [p, ...favorites()]); close(); renderTrip(); } }, ico("star"), isKept(p) ? "Remove from Favourites" : "Add to Favourites"),
    el("a.tile", { href: googleMaps(p, trip.stops), target: "_blank", rel: "noopener", onclick: () => setTimeout(close) }, ico("pin"), "Open the Google Maps app")));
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
const findCar = () => plan({ name: "My car", at: store.get("car").at }, [], true);
function saveParking() {
  if (!here) return toast("Your position is not known yet.");
  store.set("car", { at: here.at, when: Date.now() }); if (body.dataset.page === "apps") renderApps(); renderSidebar(); toast("Parking spot saved");
}
// Shotgun's own pages stand among the apps when they are not in the sidebar, so nothing can get lost.
const inSide = (n) => side().includes(n), OWN = { Maps: "drive", Music: "music", Phone: "calls" };
const ownButtons = Object.fromEntries(Object.entries(OWN).map(([n, p]) => [n, $(`#side [data-go=${p}]`)]));
// Before, only the apps below Maps, Music and Phone were kept.
const side = () => settings.side ?? [...Object.keys(OWN), ...(settings.sidebar ?? [])];
const APPS = [
  { name: "Maps", icon: "drive", colors: "#5aa1ff,#1a66d8", run: () => go("drive"), when: () => !inSide("Maps") }, { name: "Music", icon: "music", colors: "#fb5c74,#e01f35", run: () => go("music"), when: () => !inSide("Music") }, { name: "Phone", icon: "phone", colors: "#6be27a,#1f9e3a", run: () => go("calls"), when: () => !inSide("Phone") },
  { name: "Spotify", icon: "music", colors: "#3ccf6b,#128a3f", run: () => { go("music"); openLibrary(); } }, { name: "Apple Music", icon: "music", colors: "#fb5c74,#e01f35", link: "music://" },
  { name: "SoundCloud", icon: "music", colors: "#ff8a3c,#ff5500", link: "soundcloud://" }, { name: "Google Maps", icon: "pin", colors: "#5aa1ff,#1a66d8", link: "https://maps.google.com/" }, { name: "Waze", icon: "car", colors: "#3cc3e8,#0b84b0", link: "https://waze.com/ul" },
  { name: "Save parking", icon: "park", colors: "#5aa1ff,#0a5fe0", run: saveParking },
  { name: "Find my car", icon: "car", colors: "#ff9f45,#e0620a", run: findCar, when: () => store.get("car") },
  { name: "TripRank", icon: "star", colors: "#a583ff,#5b2fd0", run: () => openRank(form) },
  { name: "Settings", icon: "gear", colors: "#a5a5aa,#636366", run: () => openSettings() },
  { name: "Road cameras", icon: "cam", colors: "#5fd0d8,#147a86", link: "https://dishub.surabaya.go.id/sits_cctv" },
  { name: "WhatsApp", icon: "chat", colors: "#4cd97b,#149a54", link: "https://wa.me/" }, { name: "YouTube Music", icon: "play", colors: "#ff5a5a,#cc1420", link: "https://music.youtube.com/" }, { name: "Podcasts", icon: "mic", colors: "#c67bf0,#8540c2", link: "podcasts://" },
  { name: "Messages", icon: "chat", colors: "#6be27a,#1f9e3a", link: "sms:" }, { name: "Telegram", icon: "centre", colors: "#5cc0f0,#1c78b3", link: "tg://" },
  { name: "Gojek", icon: "shop", colors: "#35c759,#007a1a", link: "gojek://" }, { name: "Grab", icon: "food", colors: "#2fc46e,#00753d", link: "grab://" },
  { name: "Edit sidebar", icon: "apps", colors: "#8583f0,#5856d6", run: () => editSidebar() }];
const ICONS = {"Maps": "PurpleSource221/v4/87/45/ac/8745ac7c-5039-702e-d172-62f268009dae/Placeholder.mill", "Phone": "PurpleSource211/v4/18/b4/7b/18b47bb9-d7a0-bf55-e55e-4779fae6cb48/Placeholder.mill", "Music": "PurpleSource221/v4/fb/67/9a/fb679a0e-0a7d-46e2-9090-d9d990e49011/Placeholder.mill", "Google Maps": "PurpleSource211/v4/9e/4a/4a/9e4a4aa0-eeac-3004-b09e-fc6b62775ec5/Placeholder.mill", "Gojek": "PurpleSource211/v4/9d/c7/68/9dc76894-e42a-e885-6f8f-cd92b19930d1/Placeholder.mill", "Waze": "PurpleSource211/v4/83/d6/6d/83d66d8d-4cef-24cc-9c97-3cda3e959ce4/Placeholder.mill", "SoundCloud": "PurpleSource211/v4/12/8d/81/128d818f-1ded-7b01-9e95-b4ec742d0d5d/Placeholder.mill", "WhatsApp": "PurpleSource221/v4/db/99/22/db9922b0-273b-9935-d56a-a0aee8b0f45d/Placeholder.mill", "Telegram": "PurpleSource221/v4/5d/2a/6e/5d2a6e9c-0cfa-f7ca-4d53-1aa5e8704312/Placeholder.mill", "Podcasts": "PurpleSource211/v4/81/91/d9/8191d9fa-6f44-4a03-3c34-21dcd822741a/Placeholder.mill", "YouTube Music": "PurpleSource221/v4/bd/ea/b8/bdeab817-685b-17bc-7780-ad71436716e3/Placeholder.mill", "Grab": "PurpleSource221/v4/1b/be/c4/1bbec4c7-a081-a6f4-0f07-e29bc77ae45f/Placeholder.mill", "Spotify": "PurpleSource211/v4/20/ff/57/20ff57ac-2e49-bd38-d24a-86fd68e262d9/Placeholder.mill", "Messages": "PurpleSource221/v4/9a/67/f2/9a67f2bc-be6d-6000-a189-660f06626d12/Placeholder.mill", "Apple Music": "PurpleSource221/v4/fb/67/9a/fb679a0e-0a7d-46e2-9090-d9d990e49011/Placeholder.mill"};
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
  $("#apps").replaceChildren(appIcons(appPage));
  renderDots();
}
function appIcons(n) {
  return el(".icons", {}, usable().slice(n * PER_PAGE, (n + 1) * PER_PAGE).map((a) => launch(a, "", el("span", { style: `background:linear-gradient(${a.colors})` }, ico(a.icon), appImage(a.name)), a.name)));
}
function renderDots() {
  const page = body.dataset.page, now = page === "dash" ? 0 : appPage + 1;
  $("#dots").hidden = page !== "dash" && page !== "apps";
  $("#dots").replaceChildren(...Array.from({ length: pageCount() + 1 }, (_, i) => el(i === now ? "i.now" : "i")));
}

/** The apps the driver added, under Maps, Music and Phone. The list scrolls when it is longer than the screen. */
function renderSidebar() {
  $("#side").replaceChildren(...side().map((n) => {
    if (ownButtons[n]) return ownButtons[n];
    const a = usable().find((x) => x.name === n);
    if (!a) return null;
    const b = launch(a, "", el("span.app", { style: `background:linear-gradient(${a.colors})` }, ico(a.icon), appImage(a.name)));
    b.dataset.extra = "";
    return b;
  }).filter(Boolean));
  sideMore();
}
function sideMore() { const s = $("#side"); s.classList.toggle("more", s.scrollHeight - s.clientHeight - s.scrollTop > 6 || s.scrollWidth - s.clientWidth - s.scrollLeft > 6); }
$("#side").addEventListener("scroll", sideMore, { passive: true });
new ResizeObserver(sideMore).observe($("#side"));
function editSidebar() {
  form("Edit sidebar", () => [el("p.dim", { style: "grid-column:1/-1;padding:0 8px" }, "Tap to add or remove. New ones come at the end. Maps, Music and Phone move to the app pages when you remove them. The last button always stays."),
    ...APPS.filter((a) => a.name !== "Edit sidebar").map((a) => {
      const mark = el("span", { style: "margin-left:auto;display:grid" }), on = () => inSide(a.name);
      const show = () => { tile.setAttribute("aria-pressed", on()); mark.replaceChildren(ico(on() ? "check" : "plus")); };
      const tile = el("button.tile", { ariaLabel: a.name, onclick: () => { settings.side = on() ? side().filter((n) => n !== a.name) : [...side(), a.name]; save(); renderSidebar(); if (body.dataset.page === "apps") renderApps(); renderDots(); show(); } },
        el("span.badge", { style: `border-radius:10px;background:linear-gradient(${a.colors})` }, ico(a.icon), appImage(a.name)), a.name, mark);
      show();
      return tile;
    })]);
}

// The dashboard and the app pages lie side by side, like on the iPhone. Swipes count on the cards, the map takes its own.
// From the dashboard both directions lead to the apps. While something moves, only two finished pictures are shifted:
// the page changes for real when they have come to rest.
let pull = null, pulledAt = 0, turn = null;
const calm = matchMedia("(prefers-reduced-motion: reduce)"), stage = $("#stage");
const nowAt = () => (body.dataset.page === "dash" ? 0 : appPage + 1);
const nextTo = (step) => (nowAt() === 0 ? 1 : nowAt() + step);
function settle(target) { if (target === 0) go("dash"); else { go("apps"); appPage = target - 1; renderApps(); } }

/** Puts the page that comes next beside the one on screen. */
function beside(step, target) {
  const page = nowAt() === 0 ? $("#drive") : $("#apps");
  let other = null;
  if (target === 0) { other = $("#drive"); other.style.visibility = "visible"; }
  else if (target <= pageCount()) {
    other = $("#apps").cloneNode(false);
    other.style.display = "grid"; other.inert = true; other.append(appIcons(target - 1)); stage.append(other);
  }
  body.classList.add("turning");
  return { step, target, page, other, dx: 0, width: innerWidth };
}
function shift(t, dx) {
  // Past the last page it gets harder to pull.
  t.dx = t.other ? dx : dx / 4;
  t.page.style.transform = `translate3d(${t.dx}px,0,0)`;
  if (t.other) t.other.style.transform = `translate3d(${t.dx + t.step * t.width}px,0,0)`;
}
function clear(t) {
  for (const e of [t.page, t.other]) if (e) { e.style.transform = ""; e.style.visibility = ""; }
  if (t.other && t.other !== $("#drive")) t.other.remove();
  body.classList.remove("turning");
  if (turn === t) turn = null;
}
function finish(t, there) {
  turn = t;
  const end = there && t.other ? -t.step * t.width : 0, way = Math.abs(end - t.dx) / t.width;
  const run = [[t.page, 0], [t.other, t.step * t.width]].filter(([e]) => e).map(([e, home]) =>
    e.animate([{ transform: `translate3d(${home + t.dx}px,0,0)` }, { transform: `translate3d(${home + end}px,0,0)` }], { duration: 160 + 220 * way, easing: "cubic-bezier(.22,1,.36,1)", fill: "forwards" }));
  t.end = () => { if (t.done) return; t.done = true; for (const a of run) a.cancel(); clear(t); if (there && t.other) settle(t.target); };
  run[0].finished.then(t.end, () => {});
}
/** For the button and the keys. */
function turnTo(target, step) {
  turn?.end?.();
  if (target < 0 || target > pageCount() || target === nowAt()) return;
  if (calm.matches) return settle(target);
  const t = beside(step, target);
  shift(t, 0);
  finish(t, true);
}
const turnPage = (step) => { if (["dash", "apps"].includes(body.dataset.page)) turnTo(nextTo(step), step); };

stage.addEventListener("pointerdown", (e) => {
  turn?.end?.();
  pull = (body.dataset.page === "apps" || (body.dataset.page === "dash" && e.target.closest("#plan, #playing"))) && e.isPrimary ? { x: e.clientX, y: e.clientY, dx: 0, on: false, speed: 0, at: e.timeStamp, last: e.clientX, song: !!e.target.closest("#playing") && canSkip() } : null;
});
stage.addEventListener("pointermove", (e) => {
  if (!pull) return;
  const dx = e.clientX - pull.x, time = e.timeStamp - pull.at;
  if (time > 0) { pull.speed = 0.6 * ((e.clientX - pull.last) / time) + 0.4 * pull.speed; pull.at = e.timeStamp; pull.last = e.clientX; }
  if (!pull.on) {
    if (Math.abs(e.clientY - pull.y) > 12 && Math.abs(e.clientY - pull.y) > Math.abs(dx)) return void (pull = null);
    if (Math.abs(dx) < 10) return;
    pull.on = true;
    // From here on the page starts under the finger, without a jump.
    pull.x = e.clientX;
    stage.setPointerCapture(e.pointerId);
    return;
  }
  pull.dx = dx;
  if (calm.matches || !dx) return;
  if (pull.song) return void moveSong(dx);
  const step = dx < 0 ? 1 : -1;
  if (pull.turn?.step !== step) { if (pull.turn) clear(pull.turn); pull.turn = beside(step, nextTo(step)); }
  shift(pull.turn, dx);
});
/** With music a swipe on the player changes the song: it follows the finger, leaves on that side, and the other one comes in from the
    opposite side. */
let songTurn = 0;
function moveSong(dx, time = 0) {
  const card = $("#playing"), song = $(".open", card), wide = card.clientWidth;
  if (!time) songTurn++;
  song.style.transition = time ? `transform ${time}ms cubic-bezier(.22,1,.36,1), opacity ${time}ms` : "none";
  song.style.transform = dx ? `translate3d(${dx}px,0,0)` : ""; song.style.opacity = dx ? Math.max(0, 1 - Math.abs(dx) / wide * 1.1) : "";
  if (!dx && time) setTimeout(() => { if (!song.style.transform) song.style.transition = ""; }, time);
}
async function changeSong(step) {
  const mine = ++songTurn, wide = $("#playing").clientWidth;
  if (!calm.matches) moveSong(-step * wide, 170);
  await skipSong(step);
  if (mine !== songTurn || calm.matches) return;
  moveSong(step * wide); $("#playing .open").getBoundingClientRect(); moveSong(0, 420);
}
function letGo(e) {
  const p = pull;
  pull = null;
  if (!p?.on) return;
  pulledAt = Date.now();
  // A quick flick counts for where it would have ended.
  const fresh = e.timeStamp - p.at < 80, aim = p.dx + (fresh ? p.speed * 180 : 0);
  const there = e.type === "pointerup" && Math.abs(p.dx) > 24 && aim * p.dx > 0 && Math.abs(aim) > (p.song ? $("#playing").clientWidth : innerWidth) * 0.18;
  if (p.song) return void (there && Math.abs(p.dx) > 30 ? changeSong(p.dx < 0 ? 1 : -1) : moveSong(0, 350));
  if (p.turn) finish(p.turn, there);
  else if (there) { const step = p.dx < 0 ? 1 : -1; turnTo(nextTo(step), step); }
}
stage.addEventListener("pointerup", letGo); stage.addEventListener("pointercancel", letGo);
// The end of a swipe is no tap on the button under the finger.
stage.addEventListener("click", (e) => { if (Date.now() - pulledAt < 350) { e.preventDefault(); e.stopPropagation(); } }, true);
document.addEventListener("keydown", (e) => { if (!document.querySelector("dialog[open]") && !e.target.matches("input")) { if (e.key === "ArrowRight") turnPage(1); if (e.key === "ArrowLeft") turnPage(-1); } });

function eraseAll() {
  form("Erase everything?", (close) => [
    el("p.dim", { style: "grid-column:1/-1;padding:8px" }, "This removes your keys, the Spotify login, saved places, people and trips from this browser, and logs you out of TripRank. Your TripRank account stays. You can delete it under TripRank, Ranks, Account. It cannot be undone."),
    el("button.big", { style: "background:#d92f27", onclick: async () => { await leaveRank(); for (const k of Object.keys(localStorage)) if (k.startsWith("shotgun.")) localStorage.removeItem(k); location.reload(); } }, "Erase"),
    el("button.big", { onclick: close }, "Keep"),
  ]);
}
function openSettings() {
  form("Settings", (close) => [
    el("button.tile", { onclick: () => { settings.driver = settings.driver === "right" ? "left" : "right"; save(); close(); aim(); } }, badge("car", "#0a6fe8"), el("div", {}, "Driver sits on the " + settings.driver, el("small", {}, "Tap to change the dock side"))),
    el("button.tile", { onclick: () => { const steps = [0, 40, 60, 80, 100]; settings.limit = steps[(steps.indexOf(settings.limit ?? 0) + 1) % steps.length]; save(); showSpeed(); openSettings(); } }, badge("car", "#d92f27"), el("div", {}, settings.limit ? `Warn me above ${settings.limit} km/h` : "No speed warning", el("small", {}, "Tap to change"))),
    el("button.tile", { onclick: editSidebar }, badge("apps", "#5856d6"), el("div", {}, "Edit sidebar", el("small", {}, "Choose what stands there"))),
    ...["home", "work"].filter((k) => store.get(k)).map((k) => el("button.tile", { onclick: () => { store.set(k, null); renderTrip(); close(); } }, badge(k, "#636366"), el("div", {}, `Forget ${k}`, el("small.one", {}, store.get(k).name)))),
    el("button.tile", { onclick: () => { store.set("recents", null); renderKept(); close(); toast("Recent places cleared"); } }, badge("x", "#636366"), "Clear recent places"),
    el("button.tile", { onclick: () => askTraffic(true) }, badge("lights", "#0a6fe8"), el("div", {}, "Traffic keys", el("small", {}, store.get(HERE_KEY) ? `HERE: ${hereUsed().n.toLocaleString("en")} of ${HERE_LIMIT.toLocaleString("en")} free pictures used` : "TomTom or HERE"))),
    ...[["tomtom", "TomTom"], ["tomtom2", "second TomTom"], [HERE_KEY, "HERE"]].filter(([id]) => store.get(id)).map(([id, name]) => el("button.tile", { onclick: () => { store.set(id, null); showTraffic(); close(); } }, badge("lights", "#636366"), `Remove the ${name} key`)),
    spotifyLoggedIn() && el("button.tile", { onclick: () => { logOut(); close(); } }, badge("music", "#d92f27"), "Log out of Spotify"),
    el("button.tile", { onclick: eraseAll }, badge("x", "#d92f27"), el("div", {}, "Erase everything on this phone", el("small", {}, "Keys, logins, places and people"))),
    el("p.dim", { style: "grid-column:1/-1;padding:8px" }, "Everybody uses their own keys and their own Spotify. They stay in this browser and only go to the service they belong to. Shotgun never sees them. Only TripRank friends use a server, and only with an account."),
    el("p.dim", { style: "grid-column:1/-1;padding:8px" }, "Map: OpenFreeMap, OpenMapTiles, OpenStreetMap. Places: Overture Maps Foundation, OpenStreetMap (Photon). Routes: OSRM. Photon and OSRM see the places you look up. Everything else stays on this phone."),
  ]);
}

for (const [i, b] of [...$("#which").children].entries()) { b.onclick = () => useGoogle(i === 1); $(".app", b).append(appImage(i ? "Google Maps" : "Maps") || ""); }

// ---------- Against burning in ----------
// Every minute everything but the map moves by a few points, so no edge stays on the same pixels. The strip gets darker after three
// minutes without a touch, everything after ten in a parked car without a trip. A touch brings it back. "?quickrest" counts seconds as minutes.
const PLACES = [[0, 0], [3, 0], [3, 3], [0, 3], [-3, 3], [-3, 0], [-3, -3], [0, -3], [3, -3]], MINUTE = location.search.includes("quickrest") ? 1000 : 60000;
let untouched = Date.now(), nudge = 0;
setInterval(() => { nudge = (nudge + 1) % PLACES.length; const [x, y] = PLACES[nudge]; body.style.setProperty("--nx", `${x}px`); body.style.setProperty("--ny", `${y}px`); }, MINUTE);
setInterval(() => { const quiet = (Date.now() - untouched) / MINUTE, busy = trip.phase === "driving" || (here?.kmh > 3 && !lost()); body.dataset.rest = quiet > 10 && !busy ? "all" : quiet > 3 ? "dock" : ""; }, MINUTE / 12);
for (const e of ["pointerdown", "keydown"]) document.addEventListener(e, () => { untouched = Date.now(); body.dataset.rest = ""; }, true);

save(); go("dash"); renderTrip(); renderCalls(); renderSidebar();
startMusic(() => go("music"), library);
{ // A link from a friend.
  const q = new URLSearchParams(location.search), friend = readFriend(q.get("friend") ?? "");
  if (q.has("friend")) { q.delete("friend"); history.replaceState(null, "", location.pathname + (q.size ? "?" + q : "")); }
  if (friend) openRank(form, friend);
}

// ---------- Buttons ----------
// They sink in under the finger and spring back. A quick tap is over within a picture or two, so it stays down long enough to be seen.
// Large ones sink in by as many points as small ones, not by as much of their size.
let pressed = null;
const release = () => { const b = pressed; pressed = null; if (b) setTimeout(() => { if (pressed?.at !== b.at) b.at.classList.remove("down"); }, Math.max(0, 130 - (Date.now() - b.since))); };
document.addEventListener("pointerdown", (e) => {
  release();
  const at = e.target.closest?.("button, a.big, a.soft, a.tile, .icons > *");
  if (!at || at.disabled) return;
  at.style.setProperty("--in", Math.max(0.86, 1 - 9 / Math.max(1, at.offsetWidth)));
  at.classList.add("down"); pressed = { at, since: Date.now() };
}, true);
for (const e of ["pointerup", "pointercancel"]) document.addEventListener(e, release, true);
// The start of a drag is no press any more.
document.addEventListener("pointermove", () => { if (pull?.on) release(); });
