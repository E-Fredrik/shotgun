import * as maplibregl from "./vendor/maplibre-gl.mjs";
import { Announcer, Tracker, dialable, distance, duration, metres } from "./nav.js";
import { logOut, spotifyLoggedIn, startMusic } from "./music.js";
import { $, el, ico, round, setIcon, store, toast } from "./ui.js";

const body = document.body;
const settings = store.get("settings", { driver: "right", muted: false });
const save = () => { store.set("settings", settings); body.dataset.driver = settings.driver; };

// ---------- Pages ----------
function go(page) {
  body.dataset.page = page;
  for (const b of document.querySelectorAll("#dock button")) b.toggleAttribute("aria-current", b.dataset.go === page);
  $("#drive").inert = page !== "drive";
  if (page === "drive") map?.resize();
}
$("#dock").addEventListener("click", (e) => { const b = e.target.closest("[data-go]"); if (b) go(b.dataset.go); });
$("#strip").onclick = () => go("drive");
const showTime = () => ($("#clock").textContent = new Date().toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" }));
setInterval(showTime, 5000); showTime();

// ---------- Trip state ----------
// phase: idle | loading | preview | driving | arrived | failed
const trip = { phase: "idle", place: null, routes: [], chosen: 0, reason: "", tracker: null, now: null, request: 0, off: 0, lastReroute: 0, rerouting: false };
let here = null, speed = 0, course = 0, following = true, denied = false, announcer = new Announcer();

function set(phase, more = {}) { Object.assign(trip, { phase }, more); body.dataset.phase = phase; following = true; draw(); renderTrip(); aim(); }

async function choose(place) {
  const mine = ++trip.request;
  stopTalking();
  store.set("recents", [place, ...store.get("recents", []).filter((p) => p.name !== place.name || metres(p.at, place.at) > 30)].slice(0, 8));
  go("drive");
  set("loading", { place, routes: [], chosen: 0, tracker: null, now: null });
  const from = await firstFix();
  if (mine !== trip.request) return;
  if (!from) return set("failed", { reason: denied ? "Location is off, so there is no starting point." : "Your position is not known yet. Try again outside." });
  try {
    const routes = await findRoutes(from, place.at, true);
    if (mine === trip.request) set("preview", { routes });
  } catch (e) { if (mine === trip.request) set("failed", { reason: e.message }); }
}

async function findRoutes(from, to, alternatives) {
  // Start the way the car is already driving. Some places cannot, so then without it.
  if (speed > 2 && here.heading != null) {
    const ahead = await askRoutes(from, to, alternatives, `&bearings=${Math.round(here.heading) % 360},60;`).catch(() => null);
    if (ahead) return ahead;
  }
  return askRoutes(from, to, alternatives, "");
}
async function askRoutes(from, to, alternatives, extra) {
  const pair = [from, to].map((p) => p.map((n) => n.toFixed(6)).join(",")).join(";");
  let offline = true;
  // Two free servers with the same answers. The second one is the spare.
  for (const base of ["https://router.project-osrm.org/route/v1/driving/", "https://routing.openstreetmap.de/routed-car/route/v1/driving/"]) {
    try {
      const r = await fetch(`${base}${pair}?overview=full&geometries=geojson&steps=true&alternatives=${alternatives}${extra}`, { signal: AbortSignal.timeout(10000) });
      const j = await r.json();
      // The server moves far-off points to the nearest road. Across a sea that is no real answer.
      if (j.code === "NoRoute" || (j.code === "Ok" && j.waypoints.some((w) => w.distance > 5000))) { offline = false; break; }
      if (j.code === "Ok" && j.routes[0].geometry.coordinates.length > 1) return j.routes;
    } catch {}
  }
  throw new Error(offline ? "Could not get a route. Check your internet connection." : "No road route to this place.");
}

function start() {
  announcer = new Announcer();
  // iOS only lets a page speak after a tap, and this is that tap.
  const tracker = new Tracker(trip.routes[trip.chosen]);
  say(tracker.start);
  set("driving", { tracker, off: 0, rerouting: false });
  if (here) follow();
  keepAwake();
}
function end() { trip.request++; stopTalking(); set("idle", { place: null, routes: [], tracker: null, now: null }); }

function follow() {
  if (trip.phase !== "driving") return;
  const p = (trip.now = trip.tracker.update(here.at));
  const onRoute = p.off < 40;
  if (onRoute) course = p.heading;
  if (p.left < 30 && onRoute) {
    say(`You have arrived at ${trip.place.name}`);
    store.set("car", { at: here.at, when: Date.now() });
    return set("arrived", { routes: [], tracker: null, now: null });
  }
  // Off the road counts fully, driving the route backwards counts half: a U-turn looks like that for a moment.
  if (here.accuracy > 50 || (p.off <= 50 && !p.wrongWay)) trip.off = 0;
  else trip.off += p.off > 50 ? 1 : 0.5;
  if (trip.off >= 3) reroute();
  else if (onRoute) { const text = announcer.phrase(p, speed); if (text) say(text); }
  renderTurn();
}

async function reroute() {
  if (trip.rerouting || Date.now() - trip.lastReroute < 10000) return;
  Object.assign(trip, { rerouting: true, lastReroute: Date.now() });
  const mine = trip.request;
  // No signal: the old route stays on screen and the next positions try again.
  const routes = await findRoutes(here.at, trip.place.at, false).catch(() => null);
  if (mine !== trip.request || trip.phase !== "driving") return;
  trip.rerouting = false;
  if (routes) { Object.assign(trip, { routes, chosen: 0, tracker: new Tracker(routes[0]), off: 0 }); announcer = new Announcer(); draw(); follow(); }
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
$("#mute").onclick = () => { settings.muted = !settings.muted; if (settings.muted) stopTalking(); save(); renderTrip(); };

// ---------- Position and screen ----------
if ("geolocation" in navigator) {
  navigator.geolocation.watchPosition((p) => {
    const at = [p.coords.longitude, p.coords.latitude], before = here;
    denied = false;
    speed = Math.max(0, p.coords.speed ?? 0);
    const heading = Number.isFinite(p.coords.heading) && speed > 1 ? p.coords.heading : null;
    here = { at, accuracy: p.coords.accuracy, heading, when: Date.now(), standing: p.coords.speed != null && p.coords.speed < 1 };
    if (heading != null) course = heading;
    $("#speed").hidden = p.coords.speed == null;
    $("#speed b").textContent = Math.round(speed * 3.6);
    if (!before && trip.phase === "idle") map.jumpTo({ center: at, zoom: 15 });
    follow(); draw(); aim(false);
  }, (e) => { if (e.code === 1) { denied = true; here = null; $("#speed").hidden = true; renderTrip(); } }, { enableHighAccuracy: true, maximumAge: 1000 });
} else denied = true;

/** Old positions must not look like live guidance. */
// Standing still, the last position stays true for a while. Moving, it is wrong within seconds.
const lost = () => denied || !here || Date.now() - here.when > (here.standing ? 60000 : 10000);
setInterval(() => { if (trip.phase === "driving") renderTurn(); }, 2000);

async function firstFix() {
  for (let i = 0; i < 50 && !here && !denied; i++) await new Promise((r) => setTimeout(r, 200));
  return here?.at;
}
let lock;
async function keepAwake() {
  if (document.hidden || (lock && !lock.released)) return;
  try { lock = await navigator.wakeLock?.request("screen"); } catch {}
}
document.addEventListener("visibilitychange", keepAwake);
document.addEventListener("click", keepAwake);

// ---------- Map ----------
// Light map by day because it is easier to read in the sun. 6:00 to 18:00 is right near the equator.
const night = () => { const h = new Date().getHours(); return h < 6 || h >= 18; };
const styleFor = (dark) => `https://tiles.openfreemap.org/styles/${dark ? "dark" : "liberty"}`;
let dark = night(), map = null;
maplibregl.setWorkerUrl(new URL("./vendor/maplibre-gl-worker.mjs", import.meta.url).href);
map = new maplibregl.Map({ container: "map", style: styleFor(dark), center: here?.at ?? store.get("recents", [])[0]?.at ?? [112.7378, -7.2575], zoom: here ? 15 : 11, attributionControl: false, pitchWithRotate: false });
setInterval(() => { if (night() !== dark) { dark = night(); map.setStyle(styleFor(dark)); } }, 60000);
// Bad signal at the start: keep trying, or the map would stay empty for the whole drive.
map.on("error", () => { if (!map.getSource("route")) { clearTimeout(map.again); map.again = setTimeout(() => !map.getSource("route") && map.setStyle(styleFor(dark)), 4000); } });
const line = (coords) => ({ type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: coords } });
map.on("style.load", () => {
  const smooth = { "line-join": "round", "line-cap": "round" };
  for (const [id, color, width] of [["other", "#8a8f99", 7], ["edge", "#ffffff", 14], ["route", "#d4167f", 9]]) {
    map.addSource(id, { type: "geojson", data: line([]) });
    map.addLayer({ id, type: "line", source: id, layout: smooth, paint: { "line-color": color, "line-width": width } });
  }
  draw();
});
// A finger on the map stops the following until the driver asks for it again.
for (const e of ["dragstart", "rotatestart", "pitchstart", "zoomstart"]) map.on(e, (x) => { if (x.originalEvent) { following = false; $("#centre").hidden = false; } });
$("#centre").onclick = () => { following = true; $("#centre").hidden = true; aim(); };

const me = new maplibregl.Marker({ element: el(".me") }), goal = new maplibregl.Marker({ color: "#d4167f" });
const carMark = new maplibregl.Marker({ element: el(".car", {}, ico("drive")), rotationAlignment: "map", pitchAlignment: "viewport" });
const NONE = [];
function draw() {
  if (!map) return;
  if (map.getSource("route")) {
    const route = trip.routes[trip.chosen]?.geometry.coordinates ?? NONE, other = trip.phase === "preview" ? trip.routes[trip.chosen ? 0 : 1]?.geometry.coordinates ?? NONE : NONE;
    if (map.getSource("route").shown !== route || map.getSource("other").shown !== other) { map.getSource("other").setData(line(other)); map.getSource("edge").setData(line(route)); map.getSource("route").setData(line(route)); map.getSource("route").shown = route; map.getSource("other").shown = other; }
  }
  trip.place && trip.phase !== "idle" ? goal.setLngLat(trip.place.at).addTo(map) : goal.remove();
  const driving = trip.phase === "driving";
  const spot = driving && trip.now?.off < 40 ? trip.now.point : here?.at;
  if (!spot) { me.remove(); carMark.remove(); return; }
  (driving ? me : carMark).remove();
  (driving ? carMark.setRotation(course) : me).setLngLat(spot).addTo(map);
}
function aim(moved = true) {
  if (!map || !following) return;
  const h = map.getContainer().clientHeight, w = map.getContainer().clientWidth;
  if (trip.phase === "driving" && here) {
    // The car sits low on the map, so more of the road ahead is visible.
    map.easeTo({ center: trip.now?.off < 40 ? trip.now.point : here.at, bearing: course, pitch: 50, zoom: 17.2 - Math.min(2, speed / 15), padding: { top: h * 0.45, bottom: 0, left: 0, right: 0 }, duration: 1000, easing: (t) => t });
  } else if (trip.phase === "preview" && moved) {
    const box = new maplibregl.LngLatBounds();
    trip.routes.forEach((r) => r.geometry.coordinates.forEach((c) => box.extend(c)));
    map.fitBounds(box, { padding: { top: Math.min(40, h * 0.1), bottom: Math.min(170, h * 0.5), left: Math.min(40, w * 0.1), right: Math.min(40, w * 0.1) }, bearing: 0, pitch: 0, duration: 600 });
  } else if (here && ["idle", "arrived"].includes(trip.phase)) map.easeTo({ center: here.at, bearing: 0, pitch: 0, padding: { top: 0, bottom: 0, left: 0, right: 0 }, ...(moved ? { zoom: 15 } : {}), duration: 600 });
}
new ResizeObserver(() => { map.resize(); aim(); }).observe($("#pane"));

// ---------- Trip views ----------
const googleMaps = (p) => "https://www.google.com/maps/dir/?" + new URLSearchParams({ api: 1, destination: `${p.at[1]},${p.at[0]}`, travelmode: "driving", dir_action: "navigate" });
const arrival = () => new Date(Date.now() + trip.now.time * 1000).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });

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
  if (p.then) then.replaceChildren("then", ico(p.then.icon), el("span.one", { style: "font-size:16px" }, p.then.text));
  $("#trip b") && ($("#trip b").textContent = arrival());
  $("#trip small") && ($("#trip small").textContent = `${duration(p.time)} · ${distance(p.left)}`);
}

function renderTrip() {
  const { phase, place } = trip, sheet = $("#sheet");
  $("#mute").hidden = phase !== "driving";
  $("#mute").ariaLabel = settings.muted ? "Turn voice on" : "Turn voice off";
  setIcon($("#mute .ico"), settings.muted ? "mute" : "voice");
  $("#centre").hidden = following;
  sheet.hidden = phase === "driving" || (phase === "idle" && !denied);
  const close = () => round("Close", "x", end);
  const note = (title, detail, ...actions) => [el(".row", {}, el("div", { style: "flex:1;min-width:0" }, el("h2.one", {}, title), el("small", { style: "padding-left:4px;display:block" }, detail)), ...actions)];
  sheet.replaceChildren(...({
    idle: () => note("Location is off", "Allow location for this site in Settings, then reload."),
    loading: () => note(place.name, "Finding the way", close()),
    failed: () => note(place.name, trip.reason, el("button.big", { onclick: () => choose(place) }, "Try again"), close()),
    arrived: () => note(place.name, "You have arrived. Your parking spot is saved.", el("button.big", { onclick: end }, "Done")),
    preview: () => [
      el(".row", {}, el("h2.one", {}, place.name), round("Save this place", "home", () => savePlace(place)), close()),
      el(".row", {},
        trip.routes.slice(0, 2).map((r, i) => el("button.option", { "aria-pressed": i === trip.chosen, onclick: () => { trip.chosen = i; draw(); renderTrip(); } }, el("b.one", {}, duration(r.duration)), el("small.one", {}, distance(r.distance)))),
        el("a.big", { href: googleMaps(place), target: "_blank", rel: "noopener", ariaLabel: "Google Maps", style: "font-size:16px;padding:0 12px;display:grid;place-content:center;text-decoration:none;line-height:1.1;min-height:58px" }, el("span", {}, "Google"), el("span", {}, "Maps")),
        el("button.big.trip", { onclick: start }, "Go"))],
    driving: () => [],
  })[phase]());
  $("#spots").replaceChildren(...(phase === "driving"
    ? [el("div.card", { id: "trip" }, el("div", { style: "display:grid" }, el("b"), el("small.one")), el(".row", {}, el("button.soft", { ariaLabel: "Share arrival time", onclick: shareArrival, style: "padding:0;display:grid;place-items:center" }, ico("share")), el("button.soft", { ariaLabel: "End trip", onclick: end }, "End")))]
    : ["home", "work"].map((k) => { const p = store.get(k), name = k === "home" ? "Home" : "Work";
        return el("button.card.spot", { ariaLabel: p ? `Go to ${name}` : `Set ${name}`, onclick: () => (p ? choose(p) : openSearch(`Set ${name}`, (x) => { store.set(k, x); renderTrip(); })) }, ico(k), el("div", {}, name, !p && el("small", {}, "Set"))); })));
  renderTurn();
}
function shareArrival() {
  if (!trip.now) return;
  const text = `On my way to ${trip.place.name}. I should arrive around ${arrival()}.`;
  if (navigator.share) navigator.share({ text }).catch(() => {}); else navigator.clipboard?.writeText(text).then(() => toast("Copied"), () => {});
}
function savePlace(p) {
  form("Save this place", (close) => ["home", "work"].map((k) => el("button.card.tile", { onclick: () => { store.set(k, p); close(); renderTrip(); toast(`Saved as ${k}`); } }, ico(k), k === "home" ? "Home" : "Work")));
}

// ---------- Search ----------
const NEAR = [["Fuel", "amenity:fuel"], ["Parking", "amenity:parking"], ["Food", "amenity:restaurant"], ["Coffee", "amenity:cafe"], ["ATM", "amenity:atm"], ["Toilet", "amenity:toilets"], ["Rest area", "highway:rest_area"]];
let picked = choose, looking = null, typing;
function openSearch(title, done = choose) {
  picked = done;
  $("#query").value = ""; $("#query").placeholder = title; $("#query").ariaLabel = title;
  results(store.get("recents", []));
  $("#search").showModal(); $("#query").focus();
}
$("#where").onclick = () => openSearch("Where to?");
$("#near").replaceChildren(...NEAR.map(([name, tag]) => el("button.soft", { onclick: () => { clearTimeout(typing); $("#query").value = ""; $("#query").blur(); if (here) look(`reverse?lat=${here.at[1]}&lon=${here.at[0]}&radius=25&limit=15&osm_tag=${tag}`, name); else results([], "Your position is not known yet."); } }, name)));
$("#query").addEventListener("input", () => { clearTimeout(typing); looking?.abort(); const q = $("#query").value.trim(); if (q.length < 2) return results(store.get("recents", [])); typing = setTimeout(() => find(q), 350); });
$("#query").addEventListener("keydown", (e) => { if (e.key === "Enter") { clearTimeout(typing); const q = $("#query").value.trim(); if (q.length > 1) find(q); $("#query").blur(); } });
function find(q) {
  const c = q.match(/^\s*(-?\d{1,2}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)\s*$/);
  if (c && Math.abs(c[1]) <= 90 && Math.abs(c[2]) <= 180) return results([{ name: `${c[1]}, ${c[2]}`, detail: "Coordinates", at: [Number(c[2]), Number(c[1])] }]);
  look("api/?" + new URLSearchParams({ q, limit: 12, ...(here ? { lat: here.at[1], lon: here.at[0] } : {}) }), q);
}
async function look(path, words) {
  looking?.abort();
  const mine = (looking = new AbortController());
  results([], "Searching");
  const late = setTimeout(() => { mine.late = true; mine.abort(); }, 10000);
  try {
    const r = await fetch("https://photon.komoot.io/" + path, { signal: mine.signal });
    if (!r.ok) throw 0;
    const { features } = await r.json();
    if (mine !== looking) return;
    results(features.map(({ properties: p, geometry }) => ({ name: p.name || p.street || p.city || "Unnamed place", detail: [...new Set([p.street, p.district, p.city, p.state].filter(Boolean))].filter((x) => x !== p.name).slice(0, 3).join(", "), at: geometry.coordinates })), `No place found for "${words}"`);
  } catch { if (mine === looking && (mine.late || !mine.signal.aborted)) results([], "Search did not work. Check your internet connection."); } finally { clearTimeout(late); }
}
function results(places, empty = "") {
  $("#results").replaceChildren(...(places.length ? places.map((p) => el("button.card.tile.place", { onclick: () => { $("#search").close(); picked(p); } }, ico("pin"),
    el("div", {}, el("div.one", {}, p.name), p.detail && el("small.one", {}, p.detail)), here && el("small", { style: "flex:none" }, distance(metres(here.at, p.at))))) : [el("p", {}, empty)]));
}
for (const d of document.querySelectorAll("dialog")) d.addEventListener("click", (e) => { if (e.target.closest("[data-close]")) d.close(); });

function form(title, content) {
  const d = $("#form"), close = () => d.close();
  d.replaceChildren(el(".row", {}, el("h2", {}, title), round("Close", "x", close)), el(".grid.scroll", {}, content(close)));
  d.showModal();
  // Start on the page itself, not with a ring around the close button.
  d.tabIndex = -1; d.focus();
}

// ---------- Calls ----------
function renderCalls() {
  const people = store.get("people", []);
  $("#calls").replaceChildren(el(".grid", {},
    people.map((p, i) => el("a.card.tile", { href: "tel:" + p.number, ariaLabel: "Call " + p.name, oncontextmenu: (e) => { e.preventDefault(); remove(i); } }, ico("phone"), el("div", {}, el("div.one", {}, p.name), el("small.one", {}, p.number)))),
    el("button.card.tile", { onclick: keypad }, ico("apps"), "Keypad"),
    el("button.card.tile", { onclick: addPerson }, ico("plus"), el("div", {}, "Add a person", !people.length && el("small", {}, "One tap to call them"))),
    people.length > 0 && el("button.card.tile", { onclick: () => form("Remove a person", () => people.map((p, i) => el("button.card.tile", { onclick: () => { remove(i); $("#form").close(); } }, ico("x"), p.name))) }, ico("x"), "Remove a person"),
    el("button.card.tile", { onclick: handsFree }, ico("voice"), el("div", {}, "Hands-free calls", el("small", {}, "Answer without touching")))));
}
const remove = (i) => { store.set("people", store.get("people", []).filter((_, n) => n !== i)); renderCalls(); };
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
      el("button.big", { onclick: () => { const n = dialable(shown.value); n ? location.assign("tel:" + n.replace(/#/g, "%23")) : toast("Type a number first"); } }, "Call")),
      el(".pad", {}, [..."123456789*0#"].map((k) => el("button", { onclick: () => (shown.value += k) }, k))))];
  });
}
function handsFree() {
  form("Hands-free calls", () => [el("div.setup", { style: "grid-column:1/-1" },
    el("p", {}, "iOS keeps answering calls to itself, so no app can do it. These three iPhone settings make it work like CarPlay, on top of Shotgun:"),
    el("p", {}, "1. Siri, Announce Calls: Always. Siri says who is calling and you answer by voice."),
    el("p", {}, "2. Apps, Phone, Incoming Calls: Banner. A call shows a small banner and the map stays visible."),
    el("p", {}, "3. Optional: Accessibility, Touch, Call Audio Routing, Auto-Answer Calls. Turn it off again after the drive."))]);
}

// ---------- Apps ----------
function renderApps() {
  const car = store.get("car");
  const tile = (name, icon, color, link) => el(typeof link === "string" ? "a" : "button", typeof link === "string" ? { href: link } : { onclick: link }, el("span", { style: "background:" + color }, ico(icon)), name);
  $("#apps").replaceChildren(el(".icons", {},
    tile("Google Maps", "pin", "#1a73e8", "https://maps.google.com/"), tile("Waze", "car", "#0d84ad", "https://waze.com/ul"),
    tile("Spotify", "music", "#12803d", "https://open.spotify.com/"), tile("WhatsApp", "chat", "#0f805c", "https://wa.me/"), tile("Messages", "chat", "#1a8533", "sms:"),
    tile("Save parking", "car", "#6b3fc2", () => { if (!here) return toast("Your position is not known yet."); store.set("car", { at: here.at, when: Date.now() }); renderApps(); toast("Parking spot saved"); }),
    car && tile("Find my car", "pin", "#6b3fc2", `https://www.google.com/maps/dir/?api=1&destination=${car.at[1]},${car.at[0]}&travelmode=walking`),
    tile("Settings", "gear", "#5c5c5c", openSettings)));
}
function openSettings() {
  form("Settings", (close) => [
    el("button.card.tile", { onclick: () => { settings.driver = settings.driver === "right" ? "left" : "right"; save(); close(); } }, ico("car"), el("div", {}, "Driver sits on the " + settings.driver, el("small", {}, "Tap to change the dock side"))),
    ...["home", "work"].filter((k) => store.get(k)).map((k) => el("button.card.tile", { onclick: () => { store.set(k, null); renderTrip(); close(); } }, ico(k), el("div", {}, `Forget ${k}`, el("small.one", {}, store.get(k).name)))),
    el("button.card.tile", { onclick: () => { store.set("recents", null); close(); toast("Recent places cleared"); } }, ico("x"), "Clear recent places"),
    spotifyLoggedIn() && el("button.card.tile", { onclick: () => { logOut(); close(); } }, ico("music"), "Log out of Spotify"),
    el("p.dim", { style: "grid-column:1/-1;padding:8px" }, "Map: OpenFreeMap, OpenMapTiles, OpenStreetMap. Search: Photon. Routes: OSRM. They see the places you look up. Everything else stays on this phone."),
  ]);
}

save(); go("drive"); renderTrip(); renderCalls(); renderApps();
$('[data-go="apps"]').addEventListener("click", renderApps);
startMusic(() => go("music"));
