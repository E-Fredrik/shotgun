// Spotify through its Web API. Login is PKCE, so there is no secret in this page.
import { ask, lineAt } from "./lyrics.js";
import { clock } from "./nav.js";
import { $, el, ico, setIcon, store, toast } from "./ui.js";

const test = ["127.0.0.1", "localhost"].includes(location.hostname) && new URLSearchParams(location.search).get("spotify");
const ACCOUNTS = test || "https://accounts.spotify.com", API = test ? test + "/v1" : "https://api.spotify.com/v1";
const REDIRECT = location.origin + location.pathname.replace(/index\.html$/, "");
const LIBRARY = ["user-library-read", "user-library-modify", "user-follow-read"];
const SCOPE = "user-read-playback-state user-modify-playback-state user-read-currently-playing playlist-read-private playlist-read-collaborative " + LIBRARY.join(" ");

export const TEXT = {
  asleep: "Spotify is not running yet", premium: "Spotify only allows this with Premium", offline: "No connection to Spotify",
  loggedOut: "Log in to Spotify again", busy: "Spotify asked us to slow down. Back soon",
  old: "Log in once more so Shotgun may read your library", other: "Spotify did not accept that",
};
class Problem extends Error { constructor(kind, wait) { super(kind); this.kind = kind; this.wait = wait; } }

/** old: the login is from before Shotgun asked for the library. */
export const s = { track: null, playing: false, shuffle: false, at: 0, since: 0, problem: null, elsewhere: null, old: false };
let access = null, renewing = null, command = 0, quiet = 0, timer, openMusic = () => {}, library;
const loggedIn = () => !!store.get("spotify.refresh");
const position = () => Math.min(s.track?.duration ?? 0, s.at + (s.playing ? (Date.now() - s.since) / 1000 : 0));

const b64 = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=/g, "");
const random = () => b64(crypto.getRandomValues(new Uint8Array(48)));

async function logIn(id) {
  store.set("spotify.id", id);
  const verifier = random(), state = random();
  // localStorage, because iOS can come back from the login in a fresh page.
  store.set("spotify.login", { verifier, state, id });
  const challenge = b64(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(verifier)));
  location.assign(`${ACCOUNTS}/authorize?` + new URLSearchParams({ client_id: id, response_type: "code", redirect_uri: REDIRECT, state, scope: SCOPE, code_challenge_method: "S256", code_challenge: challenge }));
}

export const logInAgain = () => logIn(store.get("spotify.id", ""));

/** Runs once at start: finishes a login when Spotify has just sent us back. */
async function finishLogin() {
  const q = new URLSearchParams(location.search);
  if (!q.has("state")) return false;
  const login = store.get("spotify.login");
  store.set("spotify.login", null);
  for (const k of ["code", "state", "error"]) q.delete(k);
  const code = new URLSearchParams(location.search).get("code"), state = new URLSearchParams(location.search).get("state");
  history.replaceState(null, "", location.pathname + (q.size ? "?" + q : ""));
  if (!login || login.state !== state) toast("The login answer did not match. Try again");
  else if (!code) toast("Spotify did not allow the login");
  else await token({ grant_type: "authorization_code", code, redirect_uri: REDIRECT, client_id: login.id, code_verifier: login.verifier }).catch((e) => toast(TEXT[e.kind] ?? TEXT.offline));
  return true;
}

async function token(form) {
  const r = await fetch(ACCOUNTS + "/api/token", { method: "POST", body: new URLSearchParams(form), signal: AbortSignal.timeout(12000) }).catch(() => { throw new Problem("offline"); });
  if (r.status >= 400 && r.status < 500 && r.status !== 429) throw new Problem("loggedOut");
  if (!r.ok) throw new Problem("offline");
  const t = await r.json();
  // Logged out while this was on its way: do not log in again behind the user's back.
  if (form.refresh_token && store.get("spotify.refresh") !== form.refresh_token) throw new Problem("loggedOut");
  if (t.refresh_token) store.set("spotify.refresh", t.refresh_token);
  access = { token: t.access_token, until: Date.now() + (t.expires_in - 60) * 1000 };
  s.old = t.scope != null && LIBRARY.some((x) => !t.scope.split(" ").includes(x));
  return access.token;
}

function validToken() {
  if (access && access.until > Date.now()) return access.token;
  const refresh = store.get("spotify.refresh");
  if (!refresh) throw new Problem("loggedOut");
  // Several requests can need a new token at once. They share one renewal.
  return (renewing ??= token({ grant_type: "refresh_token", refresh_token: refresh, client_id: store.get("spotify.id", "") }).finally(() => (renewing = null)));
}

export async function send(method, path, query, body) {
  for (const retry of [true, false]) {
    // Spotify asked for a pause. It counts for every request, also when the driver keeps tapping.
    if (Date.now() < quiet) throw new Problem("busy", (quiet - Date.now()) / 1000);
    const headers = { Authorization: "Bearer " + (await validToken()) };
    if (method !== "GET") headers["Content-Type"] = "application/json";
    const r = await fetch(API + path + (query ? "?" + new URLSearchParams(query) : ""), { method, headers, body: method === "GET" ? undefined : JSON.stringify(body ?? {}), signal: AbortSignal.timeout(12000) }).catch(() => { throw new Problem("offline"); });
    const json = await r.json().catch(() => null);
    if (r.ok) return json;
    if (r.status === 401 && retry) { access = null; continue; }
    if (r.status === 401) throw new Problem("loggedOut");
    if (r.status === 403 && json?.error?.reason === "PREMIUM_REQUIRED") throw new Problem("premium");
    if (r.status === 403 && /^\/me\/(library|tracks|albums|following)/.test(path)) { s.old = true; throw new Problem("old"); }
    if (r.status === 404 && method !== "GET") throw new Problem("asleep");
    if (r.status === 404 || (r.status === 403 && path.startsWith("/playlists/"))) throw new Problem("missing");
    if (r.status === 429) { const wait = Number(r.headers.get("Retry-After")) || 30; quiet = Date.now() + wait * 1000; throw new Problem("busy", wait); }
    throw new Problem("other");
  }
}

export function failed(e) {
  const kind = e instanceof Problem ? e.kind : "offline";
  if (kind === "loggedOut" && !loggedIn()) return;
  if (kind === "loggedOut") { store.set("spotify.refresh", null); access = null; Object.assign(s, { track: null, playing: false, elsewhere: null, old: false }); library.forget(); }
  if (kind === "asleep") s.playing = false;
  s.problem = kind;
  s.problemAt = Date.now();
  render();
}

async function refresh() {
  const mine = command;
  try {
    const p = await send("GET", "/me/player");
    if (mine !== command) return 1;
    if (!p) { s.playing = false; s.elsewhere = null; s.problem = !s.track || s.problem === "asleep" ? "asleep" : null; return 6; }
    const i = p.item, art = i?.album?.images?.[0] ?? i?.images?.[0] ?? i?.show?.images?.[0];
    Object.assign(s, {
      // Leave time to read it. The next look would wipe it at once.
      problem: s.problem === "premium" && Date.now() - s.problemAt < 6000 ? "premium" : null, playing: !!p.is_playing, shuffle: !!p.shuffle_state, at: (p.progress_ms ?? 0) / 1000, since: Date.now(),
      track: i && { uri: i.uri, title: i.name, artist: i.artists?.map((a) => a.name).join(", ") ?? i.show?.name ?? "", art: art?.url, duration: i.duration_ms / 1000 },
      elsewhere: p.device && p.device.type?.toLowerCase() !== "smartphone" ? p.device.name : null,
    });
    return s.playing ? Math.max(1, Math.min(5, s.track ? s.track.duration - s.at + 0.7 : 5)) : 6;
  } catch (e) { failed(e); return e.wait ?? 8; } finally { render(); }
}

async function poll() {
  clearTimeout(timer);
  if (document.hidden || !loggedIn()) return;
  const wait = await refresh();
  clearTimeout(timer);
  timer = setTimeout(poll, wait * 1000);
}

export async function run(action) {
  const mine = ++command;
  render();
  try {
    await action();
    s.problem = null;
    // Spotify needs a moment before it reports the new state.
    await new Promise((r) => setTimeout(r, 600));
    if (mine === command) await refresh();
  } catch (e) { failed(e); }
}

const phone = async () => (await send("GET", "/me/player/devices")).devices.find((d) => d.type?.toLowerCase() === "smartphone" && !d.is_restricted)?.id;
/** Spotify can be open but idle: name the phone and it starts. */
export async function awake(method, path, query, body) {
  try { return await send(method, path, query, body); }
  catch (e) {
    const id = e.kind === "asleep" && await phone();
    if (!id) throw e;
    return send(method, path, { ...query, device_id: id }, body);
  }
}
export const start = (body) => awake("PUT", "/me/player/play", null, body);
export async function shufflePlay(body) {
  const mix = () => send("PUT", "/me/player/shuffle", { state: true });
  // An idle Spotify only takes this once it plays.
  const early = await mix().then(() => true, (e) => { if (e.kind !== "asleep") throw e; return false; });
  await start(body);
  if (!early) await mix();
}
const hold = (at) => { s.at = at; s.since = Date.now(); };
const playPause = () => { hold(position()); s.playing = !s.playing; const on = s.playing; run(() => (on ? start() : send("PUT", "/me/player/pause"))); };
const next = () => run(() => send("POST", "/me/player/next"));
// Like a car stereo: the first press goes to the start of the song.
const previous = () => (position() > 4 ? (hold(0), run(() => send("PUT", "/me/player/seek", { position_ms: 0 }))) : run(() => send("POST", "/me/player/previous")));
const shuffle = () => { s.shuffle = !s.shuffle; const on = s.shuffle; run(() => send("PUT", "/me/player/shuffle", { state: on })); };
const moveHere = () => run(async () => { const id = await phone(); if (!id) throw new Problem("asleep"); await send("PUT", "/me/player", null, { device_ids: [id], play: true }); });

// Views. Built once, then only the changing parts are updated, so a tap never lands on a button that was just replaced.
const keys = () => el(".keys", {},
  el("button", { ariaLabel: "Previous song", onclick: previous }, ico("prev")),
  el("button.pp", { onclick: playPause }, ico("play")),
  el("button", { ariaLabel: "Next song", onclick: next }, ico("next")));
const art = () => el("img.art", { alt: "", draggable: false, referrerPolicy: "no-referrer" });
const wake = () => el("a.big.wake", { href: "https://open.spotify.com", target: "_blank", rel: "noopener", style: "display:grid;place-items:center;text-decoration:none" }, "Open Spotify");

// The words in place of the cover. The line being sung is bright and stays in the middle.
let singing = false, words = null, song = "", movedAt = 0, asked = 0;
const canSing = () => !!s.track && !s.track.uri?.startsWith("spotify:episode:");
const sing = () => { singing = !singing; movedAt = 0; $("#music .words").aim = null; render(); follow(); };
const moved = () => { movedAt = Date.now(); };
const wordBox = () => el(".words.scroll", { ontouchmove: moved, onwheel: moved });

function showWords() {
  const box = $("#music .words"), on = singing && canSing();
  if (!box) return;
  $("#music").classList.toggle("singing", on);
  if (!on) return;
  const now = `${s.track.title}|${s.track.artist}|${Math.round(s.track.duration)}`;
  // A list that was just built is empty, also for the same song.
  if (now === song && box.childElementCount) return;
  song = now;
  loadWords(box, now);
}
async function loadWords(box, mine) {
  const turn = ++asked;
  words = null; movedAt = 0;
  box.replaceChildren(el("p.note", {}, "Loading"));
  const found = await ask(s.track, test || undefined);
  if (turn !== asked || mine !== song) return;
  if (found.note) {
    box.replaceChildren(el("p.note", {}, found.note));
    if (found.again) setTimeout(() => { if (turn === asked && singing) loadWords(box, mine); }, 8000);
    return;
  }
  words = found;
  box.replaceChildren(...(found.lines.length ? found.lines.map((l) => el("button", { onclick: () => jump(l.at) }, l.text || "\u266a")) : [el("p.plain", {}, found.plain)]), el("small", {}, "Lyrics from LRCLIB"));
  box.scrollTop = 0;
  follow();
}
const jump = (at) => { hold(at); movedAt = 0; follow(); run(() => send("PUT", "/me/player/seek", { position_ms: Math.round(at * 1000) })); };
function follow() {
  const box = $("#music .words");
  if (document.hidden || !words?.lines.length || !box) return;
  // A hidden box forgets how far it was scrolled.
  if (!box.checkVisibility()) { box.aim = null; return; }
  const at = lineAt(words.lines, position() + 0.2), old = $(".now", box), line = at < 0 ? null : box.children[at];
  if (old !== line) { old?.classList.remove("now"); old?.removeAttribute("aria-current"); line?.classList.add("now"); line?.setAttribute("aria-current", "true"); }
  // A finger may read ahead. Four seconds later the words come back to the song.
  if (Date.now() - movedAt < 4000) return;
  const aim = line ? line.offsetTop + line.offsetHeight / 2 - box.clientHeight / 2 : 0;
  if (box.aim !== aim || movedAt) { box.aim = aim; movedAt = 0; box.scrollTo({ top: aim, behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" }); }
}

function build() {
  $("#playing").replaceChildren(
    el("button.open", { onclick: () => openMusic(), ariaLabel: "Open music" }, art(), el("div", {}, el("b.title"), el("small.sub"))), library.heart(), el("i.line"), keys(), wake());
  if (!loggedIn()) return buildSetup();
  $("#music").replaceChildren(
    el(".player", {}, art(), wordBox(), el(".side", {},
      el(".row", {}, el("div", {}, el("h2.title.one"), el("div.sub.one.dim")), library.heart()),
      el("button.soft.move", { onclick: moveHere }), el("p.why"), el(".bar", {}, el("span"), el("i"), el("span")), keys(), wake(),
      el(".extras", {}, el("button.round.shuffle", { ariaLabel: "Shuffle", onclick: shuffle }, ico("shuffle")), el("button.round.sing", { ariaLabel: "Lyrics", onclick: sing }, ico("quote")), el("button.round", { ariaLabel: "Library", onclick: () => library.open() }, ico("list"))))),
    library.page());
}

export const browsing = () => $("#music").classList.contains("browsing");
export function browse(open) { $("#music").classList.toggle("browsing", open); render(); }

function buildSetup() {
  $("#music").classList.remove("browsing");
  const id = el("input", { value: store.get("spotify.id", ""), placeholder: "Client ID", ariaLabel: "Client ID", autocomplete: "off", spellcheck: false, maxLength: 64 });
  const go = el("button.big", { onclick: () => logIn(id.value.trim()) }, "Log in");
  const check = () => (go.disabled = !/^[\w-]{8,64}$/.test(id.value.trim()));
  id.addEventListener("input", check); check();
  $("#music").replaceChildren(el(".setup", {},
    el("h2", {}, "Connect Spotify"), el("p.why"),
    el("p", {}, "1. Open the Spotify developer page and create an app. Tick Web API."),
    el(".row", {}, el("a.soft", { href: "https://developer.spotify.com/dashboard", target: "_blank", rel: "noopener", style: "display:grid;place-items:center;text-decoration:none" }, "Open the page"),
      el("button.soft", { onclick: () => navigator.clipboard.writeText(REDIRECT).then(() => toast("Copied"), () => toast("Hold the address to copy it")) }, "Copy redirect URI")),
    el("p", {}, "2. Use this as the redirect URI: ", el("code", {}, REDIRECT)),
    el("p", {}, "3. Paste the app's Client ID here, then log in. This needs Spotify Premium."),
    el(".row", {}, id, go)));
}

function statusLine(trouble) {
  if (trouble) return trouble;
  if (!loggedIn()) return "Tap to connect";
  if (s.elsewhere) return `On ${s.elsewhere}`;
  return s.track?.artist || "Nothing playing";
}

function render() {
  if (loggedIn() !== !!$("#music .player")) build();
  const trouble = s.problem && (TEXT[s.problem] ?? TEXT.other);
  const line = statusLine(trouble);
  const cover = s.track?.art ?? "icon-180.png";
  if ($("#backdrop").getAttribute("src") !== cover) $("#backdrop").src = cover;
  for (const box of [$("#playing"), $("#music")]) {
    const set = (q, f) => box.querySelectorAll(q).forEach(f);
    set(".title", (e) => (e.textContent = s.track?.title ?? (box.id === "music" ? "Nothing playing" : "Spotify")));
    set(".sub", (e) => (e.textContent = box.id === "playing" ? line : s.track?.artist ?? "Pick one of your playlists"));
    set(".open .art, .player > .art", (e) => { if (e.getAttribute("src") !== cover) e.src = cover; });
    set(".pp", (e) => { setIcon(e.firstElementChild, s.playing ? "pause" : "play"); e.ariaLabel = s.playing ? "Pause" : "Play"; });
    set(".line", (e) => (e.hidden = !loggedIn() || s.problem === "asleep"));
    set(".keys", (e) => (e.hidden = !loggedIn() || s.problem === "asleep"));
    set(".wake", (e) => (e.hidden = !loggedIn() || s.problem !== "asleep"));
    set(".shuffle", (e) => { e.classList.toggle("on", s.shuffle); e.setAttribute("aria-pressed", s.shuffle); });
    set(".sing", (e) => { e.hidden = !canSing(); e.classList.toggle("on", singing); e.setAttribute("aria-pressed", singing); });
    set(".why", (e) => { const here = trouble && !!e.closest(".library") === browsing(); e.textContent = here ? trouble : ""; e.hidden = !here; });
    set(".move", (e) => { e.textContent = `Playing on ${s.elsewhere}. Move to this phone`; e.hidden = !s.elsewhere || !!s.problem; });
    set(".bar", (e) => (e.hidden = !s.track || !!s.problem || !!s.elsewhere));
  }
  library.show();
  showWords();
  tick();
}
function tick() {
  const share = `${100 * position() / Math.max(1, s.track?.duration ?? 1)}%`;
  $("#playing .line")?.style.setProperty("--at", s.track ? share : "0%");
  const bar = $("#music .bar");
  if (!bar || bar.hidden || !s.track) return;
  const at = position();
  bar.children[0].textContent = clock(at); bar.children[2].textContent = clock(s.track.duration);
  bar.children[1].style.setProperty("--at", share);
}

/** lists: library.js, handed in because it needs this file itself. */
export async function startMusic(open, lists) {
  openMusic = open; library = lists;
  build(); render();
  if (await finishLogin()) { build(); render(); open(); }
  document.addEventListener("visibilitychange", poll);
  setInterval(tick, 1000);
  setInterval(follow, 200);
  poll();
}
export const canSkip = () => loggedIn() && s.problem !== "asleep";
/** Goes to the next (1) or the previous (-1) song. Done when its name is known, or when it takes too long. */
export async function skipSong(step) {
  const before = s.track?.title, restart = step < 0 && position() > 4;
  (step > 0 ? next : previous)();
  for (let n = 0; n < 26 && (n < 4 || (!restart && s.track?.title === before && !s.problem)); n++) await new Promise((r) => setTimeout(r, 50));
}
export const spotifyLoggedIn = loggedIn;
/** The library, or where Spotify gets connected. */
export const openLibrary = () => { if (loggedIn()) library.open(); };
export function logOut() { command++; failed(new Problem("loggedOut")); s.problem = null; render(); }
