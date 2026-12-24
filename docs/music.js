// Spotify through its Web API. Login is PKCE, so there is no secret in this page.
import { clock } from "./nav.js";
import { $, el, ico, setIcon, store, toast } from "./ui.js";

const test = ["127.0.0.1", "localhost"].includes(location.hostname) && new URLSearchParams(location.search).get("spotify");
const ACCOUNTS = test || "https://accounts.spotify.com", API = test ? test + "/v1" : "https://api.spotify.com/v1";
const REDIRECT = location.origin + location.pathname.replace(/index\.html$/, "");
const SCOPE = "user-read-playback-state user-modify-playback-state user-read-currently-playing playlist-read-private playlist-read-collaborative";

const TEXT = {
  asleep: "Spotify is not running yet", premium: "Spotify only allows this with Premium", offline: "No connection to Spotify",
  loggedOut: "Log in to Spotify again", busy: "Spotify asked us to slow down. Back soon",
};
class Problem extends Error { constructor(kind, wait) { super(kind); this.kind = kind; this.wait = wait; } }

const s = { track: null, playing: false, shuffle: false, at: 0, since: 0, lists: [], problem: null, elsewhere: null };
let access = null, renewing = null, command = 0, timer, openMusic = () => {};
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
  return access.token;
}

function validToken() {
  if (access && access.until > Date.now()) return access.token;
  const refresh = store.get("spotify.refresh");
  if (!refresh) throw new Problem("loggedOut");
  // Several requests can need a new token at once. They share one renewal.
  return (renewing ??= token({ grant_type: "refresh_token", refresh_token: refresh, client_id: store.get("spotify.id", "") }).finally(() => (renewing = null)));
}

async function send(method, path, query, body) {
  for (const retry of [true, false]) {
    const headers = { Authorization: "Bearer " + (await validToken()) };
    if (method !== "GET") headers["Content-Type"] = "application/json";
    const r = await fetch(API + path + (query ? "?" + new URLSearchParams(query) : ""), { method, headers, body: method === "GET" ? undefined : JSON.stringify(body ?? {}), signal: AbortSignal.timeout(12000) }).catch(() => { throw new Problem("offline"); });
    const json = await r.json().catch(() => null);
    if (r.ok) return json;
    if (r.status === 401 && retry) { access = null; continue; }
    if (r.status === 401) throw new Problem("loggedOut");
    if (r.status === 403 && json?.error?.reason === "PREMIUM_REQUIRED") throw new Problem("premium");
    if (r.status === 404 && method !== "GET") throw new Problem("asleep");
    if (r.status === 429) throw new Problem("busy", Number(r.headers.get("Retry-After")) || 30);
    throw new Problem("other");
  }
}

function failed(e) {
  const kind = e instanceof Problem ? e.kind : "offline";
  if (kind === "loggedOut" && !loggedIn()) return;
  if (kind === "loggedOut") { store.set("spotify.refresh", null); access = null; Object.assign(s, { track: null, playing: false, lists: [], listsLoaded: false, elsewhere: null }); }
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
      track: i && { title: i.name, artist: i.artists?.map((a) => a.name).join(", ") ?? i.show?.name ?? "", art: art?.url, duration: i.duration_ms / 1000 },
      elsewhere: p.device && p.device.type?.toLowerCase() !== "smartphone" ? p.device.name : null,
    });
    return s.playing ? Math.max(1, Math.min(5, s.track ? s.track.duration - s.at + 0.7 : 5)) : 6;
  } catch (e) { failed(e); return e.wait ?? 8; } finally { render(); }
}

async function poll() {
  clearTimeout(timer);
  if (document.hidden || !loggedIn()) return;
  if (!s.listsLoaded) loadLists();
  const wait = await refresh();
  clearTimeout(timer);
  timer = setTimeout(poll, wait * 1000);
}

async function loadLists() {
  try {
    const { items } = await send("GET", "/me/playlists", { limit: 50 });
    s.lists = items.filter(Boolean).map((l) => ({ name: l.name, uri: l.uri, art: l.images?.[0]?.url }));
    s.listsLoaded = true;
    renderLists();
  } catch {}
}

async function run(action) {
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
async function start(body) {
  try { await send("PUT", "/me/player/play", null, body); }
  catch (e) {
    if (e.kind !== "asleep") throw e;
    // Spotify is open but idle: name the phone and it starts.
    const id = await phone();
    if (!id) throw e;
    await send("PUT", "/me/player/play", { device_id: id }, body);
  }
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
const art = () => el("img.art", { alt: "", referrerPolicy: "no-referrer" });
const wake = () => el("a.big.wake", { href: "https://open.spotify.com", target: "_blank", rel: "noopener", style: "display:grid;place-items:center;text-decoration:none" }, "Open Spotify");

function build() {
  $("#playing").replaceChildren(
    el("button.open", { onclick: () => openMusic(), ariaLabel: "Open music" }, art(), el("div", {}, el("b.title"), el("small.sub"))), el("i.line"), keys(), wake());
  if (!loggedIn()) return buildSetup();
  $("#music").replaceChildren(
    el(".player", {}, art(), el("div", {},
      el("div", {}, el("h2.title.one"), el("div.sub.one.dim")),
      el("button.soft.move", { onclick: moveHere }), el("p.why"), el(".bar", {}, el("span"), el("i"), el("span")), keys(), wake(),
      el(".extras", {}, el("button.round.shuffle", { ariaLabel: "Shuffle", onclick: shuffle }, ico("shuffle")), el("button.round", { ariaLabel: "Playlists", onclick: () => library(true) }, ico("list"))))),
    el(".library", {}, el(".row", {}, el("button.round", { ariaLabel: "Now Playing", onclick: () => library(false) }, ico("back")), el("h2", {}, "Playlists")), el(".lists.scroll")));
  renderLists();
}

const library = (open) => $("#music").classList.toggle("browsing", open);

function buildSetup() {
  library(false);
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

function renderLists() {
  $("#music .lists")?.replaceChildren(...s.lists.map((l) => el("button.list", { ariaLabel: "Play " + l.name, onclick: () => { library(false); run(() => start({ context_uri: l.uri })); } }, el("img.art", { alt: "", src: l.art ?? "icon-180.png", loading: "lazy", referrerPolicy: "no-referrer" }), el("span.two", {}, l.name))));
}

function statusLine(trouble) {
  if (trouble) return trouble;
  if (!loggedIn()) return "Tap to connect";
  if (s.elsewhere) return `On ${s.elsewhere}`;
  return s.track?.artist || "Nothing playing";
}

function render() {
  if (loggedIn() !== !!$("#music .player")) build();
  const trouble = s.problem && (TEXT[s.problem] ?? "Spotify did not accept that");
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
    set(".why", (e) => { e.textContent = trouble ?? ""; e.hidden = !trouble; });
    set(".move", (e) => { e.textContent = `Playing on ${s.elsewhere}. Move to this phone`; e.hidden = !s.elsewhere || !!s.problem; });
    set(".bar", (e) => (e.hidden = !s.track || !!s.problem || !!s.elsewhere));
  }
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

export async function startMusic(open) {
  openMusic = open;
  build(); render();
  if (await finishLogin()) { build(); render(); open(); }
  document.addEventListener("visibilitychange", poll);
  setInterval(tick, 1000);
  poll();
}
export const spotifyLoggedIn = loggedIn;
export function logOut() { command++; failed(new Problem("loggedOut")); s.problem = null; render(); }
