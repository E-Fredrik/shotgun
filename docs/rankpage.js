// The TripRank page: the drive now, the season with friends, the last trips, speed cameras.
import { bearing, distance, duration, metres } from "./nav.js";
import { Friends, Recorder, TIERS, board, daysLeft, points, readCode, score, season, tier } from "./triprank.js";
import { $, el, ico, round, store, toast } from "./ui.js";

const trips = () => store.get("trips", []);
const friends = new Friends({ get: () => store.get("rank"), set: (v) => store.set("rank", v) });
const recorder = new Recorder(trips()[0]);
const now = () => season(trips(), new Date());
const flat = ([lon, lat]) => [lon, lat];
let kept = 0, last = null, part = "Drive", by = "points", players = [], requests = [], note = "", busy = false, sent = "", cameras = [], cameraAt = null, cameraTried = 0, cameraFailed = false;
const said = new Map();

// ---------- By itself ----------
/** Every position goes through here. limit: km/h the driver set, or 0. */
export function recordDrive(here, course, limit, warn) {
  const before = recorder.trip;
  recorder.add({ at: flat(here.at), accuracy: here.accuracy, speed: here.told, when: here.when }, limit || 100, metres);
  last = { ...here, limit };
  if (recorder.trip && (recorder.trip !== before || Date.now() - kept > 15000)) keepDrive();
  watchCameras(here, course, warn);
  if (part === "Drive" && $("#form").open && $("#rank")) showDrive();
}
function keepDrive() {
  kept = Date.now();
  const t = recorder.trip;
  if (!t || t.metres < 300) return;
  const all = trips(), i = all.findIndex((x) => x.start === t.start);
  if (i >= 0) all[i] = t; else all.unshift(t);
  store.set("trips", all.slice(0, 500));
}
addEventListener("pagehide", keepDrive);
/** New points go out every few minutes, only after joining. */
setInterval(() => { if (!document.hidden) publish().catch(() => {}); }, 300000);
async function publish() {
  if (!friends.joined) return;
  const mine = JSON.stringify(now());
  if (mine === sent) return;
  await friends.publish(now()); sent = mine;
}
export const leaveRank = () => friends.leave();

/** About 30 km each way from OpenStreetMap, asked again after 15 km. */
async function watchCameras(here, course, warn) {
  if (store.get("radar") === false) return;
  if ((!cameraAt || metres(cameraAt, here.at) > 15000) && Date.now() - cameraTried > 60000) {
    cameraTried = Date.now();
    const [lon, lat] = here.at, box = [lat - 0.3, lon - 0.3, lat + 0.3, lon + 0.3].map((n) => n.toFixed(1)).join();
    const r = await fetch("https://overpass-api.de/api/interpreter", { method: "POST", body: new URLSearchParams({ data: `[out:json][timeout:20];node["highway"="speed_camera"](${box});out;` }), signal: AbortSignal.timeout(25000) }).then((x) => (x.ok ? x.json() : null)).catch(() => null);
    cameraFailed = !r;
    if (r) { cameras = r.elements.map((n) => ({ id: n.id, at: [n.lon, n.lat], limit: parseInt(n.tags?.maxspeed) || null })); cameraAt = here.at; }
  }
  const speed = here.told ?? 0;
  if (speed <= 5) return;
  for (const c of cameras) {
    const far = metres(here.at, c.at), side = Math.abs((bearing(here.at, c.at) - course + 540) % 360 - 180);
    if (far > 20 && far < Math.max(300, speed * 15) && side < 30 && Date.now() - (said.get(c.id) ?? 0) > 600000) { said.set(c.id, Date.now()); warn(`Speed camera ahead, ${distance(far)}${c.limit ? `, limit ${c.limit}` : ""}`); return; }
  }
}

// ---------- Page ----------
const wide = (...inside) => el(".whole", {}, ...inside);
const fact = (name, value) => el(".fact", {}, el("small", {}, name), el("b", {}, String(value)));
const facts = (t) => el(".facts3", {}, fact("Score", t ? score(t) : "--"), fact("Distance", distance(t?.metres ?? 0)), fact("Time", t ? duration((t.end - t.start) / 1000) : "0 min"),
  fact("Average", `${t && t.end > t.start ? Math.round(t.metres / (t.end - t.start) * 3600) : 0} km/h`), fact("Top speed", `${t?.top ?? 0} km/h`), fact("Points", t ? points(t) : 0));

export function openRank(form, code) {
  if (code) { part = "Ranks"; store.set("friendCode", code); }
  form("TripRank", () => el(".whole", { id: "rank" }));
  show();
  refresh();
}
function show() {
  const box = $("#rank");
  if (!box) return;
  box.replaceChildren(el(".tabs", {}, ["Drive", "Ranks", "Trips", "Radar"].map((n) => el("button", { ariaPressed: String(n === part), onclick: () => { part = n; show(); if (n === "Ranks") refresh(); } }, n))), el("", { id: "rankpart" }));
  ({ Drive: showDrive, Ranks: showRanks, Trips: showTrips, Radar: showRadar })[part]();
}
const put = (...inside) => $("#rankpart")?.replaceChildren(...inside.flat().filter(Boolean));

function showDrive() {
  const t = recorder.trip && Date.now() - recorder.trip.end < 120000 ? recorder.trip : null, kmh = last && Date.now() - last.when < 10000 ? last.kmh : 0;
  put(el(".drive2", {}, el(".speedo", { style: `--at:${Math.min(1, kmh / 160)}` }, el("b", {}, String(kmh)), el("small", {}, "km/h"), el("span", { className: t ? "rec" : "" }, t ? "Recording" : "Waiting")),
    el("div", {}, facts(t), el("p.dim", {}, t ? `Hard braking ${t.brakes}, hard acceleration ${t.bolts}` : "A drive records by itself above 15 km/h while this page is open, for free and without a limit."))));
}

function showTrips() {
  const all = trips().slice(0, 50);
  put(all.length ? all.map((t) => el(".tile", {}, el("b.score", { className: `score ${score(t) >= 85 ? "good" : score(t) >= 60 ? "fair" : "bad"}` }, String(score(t))),
    el("div", {}, new Date(t.start).toLocaleString("en-GB", { weekday: "short", day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }), el("small", {}, `${distance(t.metres)}, ${duration((t.end - t.start) / 1000)}, top ${t.top} km/h, ${t.brakes} hard braking`)),
    round("Delete this trip", "x", () => { store.set("trips", trips().filter((x) => x.start !== t.start)); if (recorder.trip?.start === t.start) recorder.trip = null; showTrips(); }))) : el("p.dim", {}, "Your drives show up here by themselves. They stay in this browser."));
}

function showRadar() {
  const on = store.get("radar") !== false, near = last ? cameras.map((c) => ({ ...c, far: metres(last.at, c.at) })).sort((a, b) => a.far - b.far).slice(0, 30) : [];
  put(el("button.tile", { ariaPressed: String(on), onclick: () => { store.set("radar", on ? false : null); showRadar(); } }, el("span.badge", { style: `background:${on ? "#1f9e3a" : "#636366"}` }, ico("cam")), el("div", {}, "Warn me about speed cameras", el("small", {}, on ? "On" : "Off"))),
    near.map((c) => el(".tile", {}, el("span.badge", { style: "background:#d92f27" }, ico("cam")), el("div", {}, c.limit ? `Limit ${c.limit} km/h` : "Speed camera", el("small", {}, distance(c.far))))),
    !near.length && el("p.dim", {}, cameraFailed ? "No connection to OpenStreetMap." : "OpenStreetMap knows no speed camera within 30 km."),
    el("p.dim", {}, "From OpenStreetMap, where volunteers enter them. Many cameras are missing, so always keep to the limit."));
}

/** One after the other: a tap while the list still loads must not get lost. */
let line = Promise.resolve();
const work = (action) => (line = line.then(() => act(action)));
async function act(action) {
  busy = true; note = ""; showRanks();
  try { await action(); } catch (e) { note = e.message === "offline" ? "No connection to your friends" : e.status === 429 ? "Too many requests. Try again later" : "The server did not accept that"; }
  busy = false; showRanks();
}
const fetchAll = async () => { ({ players, requests } = await friends.load()); };
const refresh = () => friends.joined && work(async () => { await publish(); await fetchAll(); });

const ends = () => { const n = daysLeft(new Date()); return n ? `The season ends in ${n} ${n === 1 ? "day" : "days"}` : "The season ends today"; };
function showRanks() {
  if (part !== "Ranks" || !$("#rankpart")) return;
  // Somebody types here: do not take the field away.
  const typing = $("#rankpart input:focus");
  if (typing?.value && busy) return;
  const mine = now(), level = tier(mine.points), me = store.get("rank"), least = TIERS.find(([n]) => n === level.name)[1];
  const top = el(".tile", {}, el("span.badge", { style: "background:#7a4de8" }, ico("star")), el("div", {}, `${level.name}, ${mine.points} points`, level.next && el(".bar2", { style: `--at:${(mine.points - least) / (level.next - least) * 100}%` }), el("small", {}, level.next ? `${level.next - mine.points} points to ${level.nextName}. ${ends()}` : `${ends()}`)));
  const says = note && el("p.say", { role: "status" }, note);
  if (!friends.joined) return put(top, says, joinForm());
  const names = { points: "Points", metres: "Distance", trips: "Trips", score: "Score" }, value = (p) => ({ points: `${p.points} pts`, metres: distance(p.metres), trips: `${p.trips} ${p.trips === 1 ? "trip" : "trips"}`, score: p.score })[by];
  const all = board([...players, { uid: friends.uid, name: me.name, car: me.car, ...mine }], by, mine.month);
  const field = el("input", { placeholder: "Their code", ariaLabel: "Their code", maxLength: 120, autocomplete: "off", autocapitalize: "characters", spellcheck: false, value: store.get("friendCode", "") });
  const add = () => { const code = readCode(field.value); if (!code) { note = "A code has 8 letters and numbers"; return showRanks(); } store.set("friendCode", null); field.value = ""; work(async () => {
    const r = await friends.invite(code); note = { self: "That is your own code", unknown: "Nobody has this code", sent: "Asked. You see each other when they accept" }[r]; }); };
  const link = `${location.origin}${location.pathname}?friend=${me.code}`;
  put(top, says,
    requests.map((r) => el(".tile", {}, el("div", {}, r.name, el("small", {}, "Wants to be your friend")), el("button.big", { disabled: busy, onclick: () => work(async () => { await friends.accept(r.uid); await fetchAll(); }) }, "Accept"), round("Decline", "x", () => work(async () => { await friends.decline(r.uid); await fetchAll(); })))),
    el(".tabs", {}, Object.entries(names).map(([k, n]) => el("button", { ariaPressed: String(k === by), onclick: () => { by = k; showRanks(); } }, n))),
    all.map((p, i) => el(p.uid === friends.uid ? ".tile.you" : ".tile", {}, el("b.score", {}, String(i + 1)), el("div", {}, el("div.one", {}, p.uid === friends.uid ? `${p.name} (you)` : p.name), p.car && el("small.one", {}, p.car)), el("b", {}, String(value(p))),
      p.uid !== friends.uid && round(`Remove ${p.name}`, "x", () => { if (confirm(`Remove ${p.name}?`)) work(async () => { await friends.remove(p.uid); await fetchAll(); }); }))),
    el(".row", {}, field, el("button.big", { onclick: add, disabled: busy }, "Add friend")),
    el(".tile", {}, el("div", {}, el("small", {}, "Your code"), el("code.mine", {}, `${me.code.slice(0, 4)}-${me.code.slice(4)}`)), el("button.soft", { onclick: () => (navigator.share ? navigator.share({ text: "Drive against me on Shotgun", url: link }) : navigator.clipboard.writeText(link).then(() => toast("Link copied"))).catch(() => {}) }, "Send")),
    el("button.soft", { onclick: () => { if (confirm("Leave the ranking? Your data is deleted from the server.")) work(async () => { await friends.leave(); players = []; requests = []; sent = ""; }); } }, "Leave the ranking"));
}
function joinForm() {
  const name = el("input", { placeholder: "Your name", ariaLabel: "Your name", maxLength: 24, autocomplete: "nickname" }), car = el("input", { placeholder: "Your car, if you like", ariaLabel: "Your car", maxLength: 30, autocomplete: "off" });
  const go = el("button.big", { disabled: true, onclick: () => { const me = { name: name.value.trim(), car: car.value.trim() }; name.blur(); car.blur(); work(async () => { await friends.join(me, now()); sent = JSON.stringify(now()); await fetchAll(); }); } }, "Join");
  name.addEventListener("input", () => (go.disabled = !name.value.trim() || busy));
  return wide(el("h2", {}, "Drive with friends"), el(".row", {}, name, car, go), el("p.dim", {}, "Free, without an account. Only friends you accept see your name, car, and this month's kilometres, trips, score and points. Never where you drive. It is kept on Google's Firebase, and Leave deletes it."));
}
