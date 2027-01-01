// The TripRank page: the drive now, the season with friends, the last trips, speed cameras.
import { bearing, distance, duration, metres } from "./nav.js";
import { allowed, isEmail, nameTrouble, strength, tidyName } from "./password.js";
import { Friends, Recorder, TIERS, board, daysLeft, explain, points, readFriend, score, season, tier } from "./triprank.js";
import { isSharing, leaveLive, livePosition, setPeople, showLive } from "./livepage.js";
import { $, el, ico, round, store, toast } from "./ui.js";

const trips = () => store.get("trips", []);
const device = store.get("device") ?? Array.from(crypto.getRandomValues(new Uint8Array(8)), (n) => n.toString(16).padStart(2, "0")).join("");
store.set("device", device);
// The logins without an account, from before 30 December 2026, do not work any more.
if (store.get("rank") && !store.get("rank").email) store.set("rank", null);
export const friends = new Friends({ get: () => store.get("rank"), set: (v) => store.set("rank", v) }, device);
const recorder = new Recorder(trips()[0]);
const now = () => season(trips(), new Date());
const flat = ([lon, lat]) => [lon, lat];
let kept = 0, last = null, part = "Drive", by = "points", players = [], requests = [], note = "", busy = false, sent = "", all = null, mode = "login", cameras = [], cameraAt = null, cameraTried = 0, cameraFailed = false;
const said = new Map();

// ---------- By itself ----------
/** Every position goes through here. limit: km/h the driver set, or 0. */
export function recordDrive(here, course, limit, warn) {
  const before = recorder.trip;
  recorder.add({ at: flat(here.at), accuracy: here.accuracy, speed: here.told, when: here.when }, limit || 100, metres);
  last = { ...here, limit };
  if (recorder.trip && (recorder.trip !== before || Date.now() - kept > 15000)) keepDrive();
  watchCameras(here, course, warn); livePosition(here, course);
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
  all = await friends.publish(now()); sent = mine;
}
export const leaveRank = async () => { await leaveLive(); friends.logOut(); };
/** The list of friends for the map. */
export const loadFriends = async () => { ({ players, requests } = await friends.load()); setPeople(players); };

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

export function openRank(form, friend) {
  if (friend) { part = "Ranks"; store.set("friendName", friend); if (!friends.me) mode = "register"; }
  form("TripRank", () => el(".whole", { id: "rank" }));
  show();
  refresh();
}
function show() {
  const box = $("#rank");
  if (!box) return;
  box.replaceChildren(el(".tabs", {}, ["Drive", "Ranks", "Friends", "Trips", "Radar"].map((n) => el("button", { ariaPressed: String(n === part), onclick: () => { part = n; show(); if (["Ranks", "Friends"].includes(n)) refresh(); } }, n))), el("", { id: "rankpart" }));
  showLive(null);
  ({ Drive: showDrive, Friends: showFriends, Ranks: showRanks, Trips: showTrips, Radar: showRadar })[part]();
}
const put = (...inside) => $("#rankpart")?.replaceChildren(...inside.flat().filter(Boolean));

function showDrive() {
  const t = recorder.trip && Date.now() - recorder.trip.end < 120000 ? recorder.trip : null, kmh = last && Date.now() - last.when < 10000 ? last.kmh : 0;
  put(el(".drive2", {}, el(".speedo", { style: `--at:${Math.min(1, kmh / 160)}` }, el("b", {}, String(kmh)), el("small", {}, "km/h"), el("span", { className: t ? "rec" : "" }, t ? "Recording" : "Waiting")),
    el("div", {}, facts(t), el("p.dim", {}, t ? `Hard braking ${t.brakes}, hard acceleration ${t.bolts}` : "A drive records by itself above 15 km/h while this page is open, for free and without a limit."))));
}

function showFriends() {
  if (friends.joined) return showLive(put);
  put(el("p.dim", {}, "See the cars of your friends on the map, and show them yours when you want to. That needs a free account."), el("button.big", { onclick: () => { part = "Ranks"; show(); } }, "Log in or create one"));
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
/** The account page stays while the list loads behind it. */
let inAccount = false;
const redraw = () => { if (part === "Friends") { if (!friends.joined || !$("#rankpart")?.querySelector(".picks")) show(); } else if (!inAccount || !friends.joined) showRanks(); };
async function act(action) {
  busy = true; note = ""; redraw();
  try { await action(); } catch (e) { note = explain(e); if (e.code === "LOGGED_OUT") { players = []; requests = []; sent = ""; all = null; mode = "login"; } }
  busy = false; redraw();
}
const fetchAll = loadFriends;
const refresh = () => friends.joined && work(async () => { await publish(); await fetchAll(); });

const ends = () => { const n = daysLeft(new Date()); return n ? `The season ends in ${n} ${n === 1 ? "day" : "days"}` : "The season ends today"; };
function showRanks() {
  if (part !== "Ranks" || !$("#rankpart")) return;
  inAccount = false;
  if (!friends.joined) return showDoor();
  // Somebody types here: do not take the field away.
  if ($("#rankpart input:focus")?.value && busy) return;
  const me = friends.me, mine = all?.month === now().month ? all : now(), level = tier(mine.points), least = TIERS.find(([n]) => n === level.name)[1];
  const top = el(".tile", {}, el("span.badge", { style: "background:#7a4de8" }, ico("star")), el("div", {}, `${level.name}, ${mine.points} points`, level.next && el(".bar2", { style: `--at:${(mine.points - least) / (level.next - least) * 100}%` }), el("small", {}, level.next ? `${level.next - mine.points} points to ${level.nextName}. ${ends()}` : ends())));
  const names = { points: "Points", metres: "Distance", trips: "Trips", score: "Score" }, value = (p) => ({ points: `${p.points} pts`, metres: distance(p.metres), trips: `${p.trips} ${p.trips === 1 ? "trip" : "trips"}`, score: p.score })[by];
  const table = board([...players, { uid: friends.uid, name: me.name, car: me.car, ...mine }], by, mine.month);
  const field = el("input", { placeholder: "Their username", ariaLabel: "Their username", maxLength: 120, autocomplete: "off", autocapitalize: "none", spellcheck: false, value: store.get("friendName", "") });
  const add = () => { const name = readFriend(field.value); if (!name) return; store.set("friendName", null); field.value = ""; work(async () => {
    if (players.some((p) => p.name === name)) { note = "You are friends already"; return; }
    const asked = requests.find((r) => r.name === name); if (asked) { await friends.accept(asked.uid); await fetchAll(); return; }
    note = { self: "That is you", unknown: `Nobody is called ${name}`, sent: `Asked ${name}. You see each other after a yes` }[await friends.invite(name)]; }); };
  const link = `${location.origin}${location.pathname}?friend=${me.name}`;
  put(top, note && el("p.say", { role: "status" }, note),
    !me.verified && el(".tile", {}, el("div", {}, "Confirm your email", el("small", {}, `A link was sent to ${me.email}. Look in the spam folder too`)), el("button.soft", { onclick: () => work(async () => { await friends.look(); if (!friends.me.verified) { await friends.sendCheck(); note = "Sent again. Open the link, then come back"; } }) }, "Check")),
    requests.map((r) => el(".tile", {}, el("div", {}, r.name, el("small", {}, "Wants to be your friend")), el("button.big", { disabled: busy, onclick: () => work(async () => { await friends.accept(r.uid); await fetchAll(); }) }, "Accept"), round(`Decline ${r.name}`, "x", () => work(async () => { await friends.decline(r.uid); await fetchAll(); })))),
    el(".tabs", {}, Object.entries(names).map(([k, n]) => el("button", { ariaPressed: String(k === by), onclick: () => { by = k; showRanks(); } }, n))),
    table.map((p, i) => el(p.uid === friends.uid ? ".tile.you" : ".tile", {}, el("b.score", {}, String(i + 1)), el("div", {}, el("div.one", {}, p.uid === friends.uid ? `${p.name} (you)` : p.name), p.car && el("small.one", {}, p.car)), el("b", {}, String(value(p))),
      p.uid !== friends.uid && round(`Remove ${p.name}`, "x", () => { if (confirm(`Remove ${p.name}?`)) work(async () => { await friends.remove(p.uid); await fetchAll(); }); }))),
    el(".row", {}, field, el("button.big", { onclick: add, disabled: busy }, "Add friend")),
    el(".row", {}, el("button.soft", { onclick: () => (navigator.share ? navigator.share({ text: `Drive against me on Shotgun. I am ${me.name}`, url: link }) : navigator.clipboard.writeText(link).then(() => toast("Link copied"))).catch(() => {}) }, "Send my link"), el("button.soft", { onclick: showAccount }, "Account")));
}

// ---------- Account ----------
const labels = { user: { placeholder: "Username", autocomplete: "username", autocapitalize: "none", spellcheck: false }, email: { placeholder: "Email", type: "email", autocomplete: "email", autocapitalize: "none", spellcheck: false }, old: { placeholder: "Password", type: "password", autocomplete: "current-password" }, fresh: { placeholder: "New password", type: "password", autocomplete: "new-password" }, car: { placeholder: "Your car, if you like", maxLength: 30, autocomplete: "off" } };
const input = (kind, more = {}) => { const p = { ...labels[kind], ...more }; return el("input", { ariaLabel: p.placeholder, ...p }); };
/** A password with a button to look at it. */
function secret(kind, more) {
  const field = input(kind, more), eye = el("button.soft.eye", { type: "button", ariaLabel: "Show password", ariaPressed: "false", onclick: () => { const on = field.type === "password"; field.type = on ? "text" : "password"; eye.textContent = on ? "Hide" : "Show"; eye.setAttribute("aria-pressed", on); } }, "Show");
  return { field, box: el(".secret", {}, field, eye) };
}
/** The bar under a new password. personal: what others know about this person. */
function meter(field, personal) {
  const bars = Array.from({ length: 4 }, () => el("i")), words = el("small", { role: "status" }), box = el(".meter", {}, el(".bars", {}, bars), words);
  const show = () => { const s = strength(field.value, personal()); box.dataset.level = s.level; bars.forEach((b, i) => b.toggleAttribute("data-on", i < s.level)); words.textContent = [s.label, s.hint].filter(Boolean).join(". "); };
  field.addEventListener("input", show); show();
  return { box, show };
}
/** A real form, so the browser offers to save the password. check: returns what is missing, or nothing. */
function entry(title, about, parts, go, check, action) {
  const says = el("p.say", { role: "alert" }), button = el("button.big", { type: "submit" }, go);
  // An old complaint next to a new password only confuses.
  const f = el("form.entry", { novalidate: "", oninput: () => (says.textContent = ""), onsubmit: async (e) => {
    e.preventDefault();
    if (button.disabled) return;
    const missing = check(); says.textContent = missing ?? "";
    if (missing) return;
    button.disabled = true; button.textContent = "Wait";
    try { await action((text) => (says.textContent = text)); } catch (x) { says.textContent = explain(x); }
    button.disabled = false; button.textContent = go;
  } }, title && el("h2", {}, title), about && el("p.dim", {}, about), ...parts, says, button);
  return f;
}
const newSecret = (field, personal) => (allowed(field.value, personal) ? null : strength(field.value, personal).hint || "Pick a stronger password");
const inside = async () => { part = "Ranks"; note = ""; showRanks(); await refresh(); };

function showDoor() {
  const link = (text, to) => el("button.link", { type: "button", onclick: () => { mode = to; note = ""; showRanks(); } }, text), says = note && el("p.say", { role: "status" }, note);
  // Logged in, but the username was taken in the last moment.
  if (friends.me) { mode = "name"; } else if (mode === "name") mode = "login";
  const user = input("user", { maxLength: 21, value: "" }), free = el("small.dim", { role: "status" }), email = input("email"), car = input("car"), pass = secret(mode === "register" ? "fresh" : "old", mode === "register" ? { placeholder: "Password" } : {});
  let asked = 0, timer;
  user.addEventListener("input", () => { const mine = ++asked, name = tidyName(user.value), wrong = nameTrouble(name); clearTimeout(timer); free.textContent = !name ? "" : wrong ?? "";
    if (name && !wrong) timer = setTimeout(async () => { const ok = await friends.isFree(name).catch(() => null); if (mine === asked && ok != null) free.textContent = ok ? `${name} is free` : `${name} is taken`; }, 400); });
  if (mode === "register") {
    const personal = () => [tidyName(user.value), email.value.trim()], bar = meter(pass.field, personal);
    user.addEventListener("input", bar.show); email.addEventListener("input", bar.show);
    return put(says, entry("Create an account", "For friends and ranks. Everything else in Shotgun works without one. Friends see your username, car and this month's kilometres, trips, score and points, never your email. They see where you drive only if you switch that on under Friends. It is kept on Google's Firebase.", [user, free, email, pass.box, bar.box, car], "Create account",
      () => nameTrouble(tidyName(user.value)) ?? (isEmail(email.value.trim()) ? null : "Type your email address") ?? newSecret(pass.field, personal()),
      async () => { try { await friends.register({ name: tidyName(user.value), car: car.value.trim(), email: email.value.trim(), password: pass.field.value }, now()); } catch (e) { if (!friends.me) throw e; note = explain(e); return showRanks(); } toast("Welcome. Confirm your email with the link we sent"); await inside(); }), link("I have an account", "login"));
  }
  if (mode === "forgot") return put(says, entry("Forgot your password", "You get a mail with a link to set a new one.", [email], "Send the link", () => (isEmail(email.value.trim()) ? null : "Type your email address"),
    async (say) => { await friends.forgot(email.value.trim()); say("If this email has an account, the link is on its way. Look in the spam folder too"); }), link("Back to log in", "login"));
  if (mode === "name") return put(says, entry("Pick a username", "Your account is ready. It only needs a name.", [user, free, car], "Take it", () => nameTrouble(tidyName(user.value)), async () => { await friends.claim(tidyName(user.value), car.value.trim(), now()); await inside(); }),
    el("button.link", { type: "button", onclick: async () => { await leaveRank(); showRanks(); } }, "Log out"));
  put(says, entry("Log in", "See your friends and your rank.", [email, pass.box], "Log in", () => (isEmail(email.value.trim()) ? (pass.field.value ? null : "Type your password") : "Type your email address"),
    async () => { await friends.logIn(email.value.trim(), pass.field.value); await inside(); }), el(".row.links", {}, link("Create an account", "register"), link("Forgot password", "forgot")));
}

function showAccount() {
  inAccount = true;
  const me = friends.me, back = el("button.soft", { type: "button", onclick: showRanks }, "Back to the ranks");
  const user = input("user", { value: me.name, maxLength: 21 }), car = input("car", { value: me.car ?? "" }), old = secret("old", { placeholder: "Current password" }), fresh = secret("fresh"), bar = meter(fresh.field, () => [me.name, me.email]);
  const mailPass = secret("old", { placeholder: "Current password" }), mail = input("email", { placeholder: "New email" }), endPass = secret("old", { placeholder: "Current password" }), sure = input("user", { placeholder: `Type ${me.name} to confirm`, autocomplete: "off" });
  // A hidden username lets the browser save the new password under the right account.
  const who = () => el("input", { type: "text", autocomplete: "username", value: me.email, hidden: true, readOnly: true });
  const section = (name, content) => el("details.tile2", {}, el("summary", {}, name), content);
  put(el(".tile", {}, el("div", {}, me.name, el("small", {}, `${me.email}, ${me.verified ? "confirmed" : "not confirmed yet"}`))),
    section("Username and car", entry(null, "Friends see the new name at once. Your old one becomes free for others.", [user, car], "Save", () => nameTrouble(tidyName(user.value)), async () => { await friends.claim(tidyName(user.value), car.value.trim(), all?.month === now().month ? all : now()); toast("Saved"); showAccount(); })),
    section("Change password", entry(null, "All your other phones and browsers are logged out.", [who(), old.box, fresh.box, bar.box], "Change password", () => (!old.field.value ? "Type your current password" : old.field.value === fresh.field.value ? "That is the same password" : newSecret(fresh.field, [me.name, me.email])), async () => { await friends.changePassword(old.field.value, fresh.field.value); toast("Password changed"); showAccount(); })),
    section("Change email", entry(null, "The new address gets a link. It changes when you open it, then log in again.", [who(), mailPass.box, mail], "Send the link", () => (!mailPass.field.value ? "Type your current password" : isEmail(mail.value.trim()) ? null : "Type the new email address"), async (say) => { await friends.changeEmail(mailPass.field.value, mail.value.trim()); say(`Open the link in the mail to ${mail.value.trim()}`); })),
    el("button.soft", { type: "button", onclick: async () => { await leaveRank(); players = []; requests = []; sent = ""; all = null; mode = "login"; showRanks(); } }, "Log out"),
    section("Delete account", entry(null, "Your account, username, points and friendships are deleted for good. Your trips stay in this browser.", [who(), endPass.box, sure], "Delete my account", () => (!endPass.field.value ? "Type your current password" : tidyName(sure.value) === me.name ? null : `Type ${me.name} to confirm`), async () => { await friends.deleteAccount(endPass.field.value); players = []; requests = []; sent = ""; all = null; mode = "login"; note = "Your account is deleted"; showRanks(); })),
    back);
}
