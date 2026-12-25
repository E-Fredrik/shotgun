// The driver's whole Spotify: lists, search, the queue and likes. music.js does the login, the requests and the playing.
import { $, el, ico, round, toast } from "./ui.js";
import { awake, browse, browsing, failed, logInAgain, run, s, send, shufflePlay, start, TEXT } from "./music.js";
import { following, likeable, readGroups, readSongs } from "./songs.js";

const calm = matchMedia("(prefers-reduced-motion: reduce)");
const paged = (path, limit, read) => async (from = 0) => {
  const r = await send("GET", path, { limit, offset: from });
  return { items: read(r?.items), next: r?.next ? from + limit : null, total: r?.total };
};
// locked: needs a login that allows the library.
const TABS = {
  Playlists: { get: paged("/me/playlists", 50, readGroups), empty: "No playlists yet" },
  "Liked Songs": { get: paged("/me/tracks", 50, (rows) => readSongs(rows)), empty: "No liked songs yet", locked: true, liked: true },
  Albums: { get: paged("/me/albums", 50, readGroups), empty: "No saved albums yet", locked: true },
  Artists: { empty: "You follow no artists yet", locked: true, get: async (after) => {
    const { artists } = await send("GET", "/me/following", { type: "artist", limit: 50, ...(after && { after }) });
    return { items: readGroups(artists.items), next: (artists.next && artists.cursors?.after) || null };
  } },
  Queue: { get: async () => ({ items: readSongs((await send("GET", "/me/player/queue"))?.queue), next: null }), empty: "The queue is empty" },
};
async function lookUp(words) {
  const r = await send("GET", "/search", { q: words, type: "track,playlist,album,artist", limit: 10 });
  const part = (title, items) => (items.length ? [{ kind: "head", title }, ...items] : []);
  return { next: null, items: [...part("Songs", readSongs(r.tracks?.items)), ...part("Playlists", readGroups(r.playlists?.items)), ...part("Albums", readGroups(r.albums?.items)), ...part("Artists", readGroups(r.artists?.items))] };
}

/** One list, whatever is in it. next: where the next part starts, undefined before the first one, null after the last. */
const lane = (kind) => ({ ...kind, items: [], next: undefined, loading: false, trouble: null, top: 0, born: Date.now() });
let tab = "Playlists", lanes = {}, opened = null, search = null, wanted = null, typing;
const view = () => opened ?? search ?? lanes[tab];

async function more(l) {
  if (l.loading || l.next === null || l.trouble) return;
  l.loading = true; draw();
  try {
    if (l.locked && s.old) throw Object.assign(new Error(), { kind: "old" });
    const { items, next, total } = await l.get(l.next), known = new Set(l.liked && l.items.map((x) => x.uri));
    l.items.push(...items.filter((x) => !known.has(x.uri)));
    l.next = next; l.total = total;
    if (l.liked) for (const x of items) if (!saving.has(x.uri)) likes.set(x.uri, true);
  } catch (e) {
    l.trouble = e.kind ?? "offline";
    if (e.kind === "loggedOut") failed(e);
  }
  l.loading = false; draw();
}

function choose(name) {
  clearTimeout(typing);
  tab = name; opened = search = wanted = null; box.value = "";
  // The queue changes all the time, the others now and then, on another device.
  if (!lanes[name] || lanes[name].trouble || name === "Queue" || Date.now() - lanes[name].born > 600000) lanes[name] = lane(TABS[name]);
  draw();
}
function openGroup(group, e) {
  const path = `/${group.kind}s/${encodeURIComponent(group.id)}`;
  opened = lane({ group, empty: "No songs in here", get: group.kind === "album" ? paged(path + "/tracks", 50, (rows) => readSongs(rows, group.art)) : paged(path + "/items", 100, (rows) => readSongs(rows)) });
  hold(e); draw();
}
function find() {
  const words = box.value.trim();
  clearTimeout(typing);
  if (!words) { search = wanted = null; return draw(); }
  typing = setTimeout(async () => {
    if (wanted?.words === words) return;
    const mine = (wanted = lane({ words, empty: "Nothing found", get: () => lookUp(words) }));
    // What was found before stays until the new answer is here. An answer nobody waits for any more is dropped.
    search ??= mine;
    await more(mine);
    if (mine === wanted) { search = mine; draw(); }
  }, 350);
}
/** Loads a list again and swaps it when the new one is here. */
async function renew(name) {
  const old = lanes[name], fresh = lane(TABS[name]);
  if (!old || old.loading) return;
  await more(fresh);
  if (lanes[name] === old && !fresh.trouble) { fresh.top = old.top; lanes[name] = fresh; draw(); }
}

// ---------- Playing ----------
// The second half of a double tap must not hit what has just come under the finger.
let still = { until: 0 };
const hold = (e) => (still = { until: Date.now() + 400, x: e.clientX, y: e.clientY });
$("#music").addEventListener("click", (e) => { if (Date.now() < still.until && Math.hypot(e.clientX - still.x, e.clientY - still.y) < 40) { e.preventDefault(); e.stopPropagation(); } }, true);

const playSong = (l, song) => run(() => start(l.group ? { context_uri: l.group.uri, offset: { uri: song.uri } } : { uris: following(l.items, song) }));
function playGroup(group, e) { browse(false); hold(e); run(() => start({ context_uri: group.uri })); }
const playAll = (l) => run(() => start(l.group ? { context_uri: l.group.uri } : { uris: following(l.items, l.items[0]) }));
const shuffleAll = (l) => run(async () => {
  if (l.group) return shufflePlay({ context_uri: l.group.uri });
  // Spotify only takes 50 songs, so start somewhere in all of them, not always with the newest.
  const from = Math.floor(Math.random() * Math.max(1, (l.total ?? 0) - 49)), items = from ? (await l.get(from)).items : l.items;
  await shufflePlay({ uris: following(items, items[0]) });
});
const adding = new Set();
async function addToQueue(uri) {
  if (adding.has(uri)) return;
  adding.add(uri);
  try {
    await awake("POST", "/me/player/queue", { uri });
    toast("Added to the queue", 2200);
    setTimeout(renew, 600, "Queue");
  } catch (e) { tell(e); }
  setTimeout(() => adding.delete(uri), 800);
}
function tell(e) {
  // These two already change what the page shows.
  if (e.kind === "asleep" || e.kind === "loggedOut") return failed(e);
  toast(TEXT[e.kind] ?? TEXT.other);
}

// ---------- Likes ----------
let likes = new Map();
const saving = new Set(), asking = new Set();
async function askLikes(uris) {
  if (s.old) return;
  const mine = likes, open = [...new Set(uris)].filter((u) => likeable(u) && !mine.has(u) && !asking.has(u));
  open.forEach((u) => asking.add(u));
  try {
    for (let i = 0; i < open.length; i += 40) {
      const part = open.slice(i, i + 40), known = await send("GET", "/me/library/contains", { uris: part.join() });
      part.forEach((u, n) => { if (!mine.has(u)) mine.set(u, !!known[n]); });
      hearts();
    }
  } catch {} finally { open.forEach((u) => asking.delete(u)); }
}
async function like(uri) {
  if (s.old) return toast(TEXT.old);
  const mine = likes;
  let sure = mine.get(uri) ?? false;
  mine.set(uri, !sure); hearts();
  // One request after the other: with two at once the older one could win.
  if (saving.has(uri)) return;
  saving.add(uri);
  try {
    while (sure !== mine.get(uri)) {
      const want = mine.get(uri);
      await send(want ? "PUT" : "DELETE", "/me/library", { uris: uri });
      sure = want;
      const l = lanes["Liked Songs"];
      if (l && !(l === shown && list?.clientHeight)) renew("Liked Songs");
      // On screen the row stays, so a slip of the finger can be taken back. The songs behind it moved up by one.
      else if (l?.next && !want) l.next--;
    }
  } catch (e) { mine.set(uri, sure); tell(e); } finally { saving.delete(uri); hearts(); }
}
const heart = (uri) => el("button.heart", { "data-uri": uri, onclick: (e) => like(e.currentTarget.dataset.uri) }, ico("heart"));
function hearts() {
  for (const b of document.querySelectorAll(".heart")) {
    const on = !!likes.get(b.dataset.uri);
    b.setAttribute("aria-pressed", on); b.ariaLabel = on ? "Remove from Liked Songs" : "Like";
  }
}

// ---------- Views ----------
let box, back, title, tabs, list, note, shown, count;
const cover = (art) => el("img.art", { alt: "", src: art ?? "icon-180.png", loading: "lazy", draggable: false, referrerPolicy: "no-referrer" });

function page() {
  shown = null;
  box = el("input", { type: "search", placeholder: "Search Spotify", ariaLabel: "Search Spotify", maxLength: 250, autocomplete: "off", autocorrect: "off", spellcheck: false, enterKeyHint: "search", oninput: find, onkeydown: (e) => { if (e.key === "Enter") box.blur(); } });
  back = round("Now Playing", "back", () => { if (!opened) return browse(false); opened = null; draw(); });
  title = el("h2.one");
  tabs = el(".tabs", { role: "group", ariaLabel: "Library" }, Object.keys(TABS).map((name) => el("button", { onclick: () => choose(name) }, name)));
  note = el(".note");
  list = el(".lists.scroll", { onscroll: () => { if (shown) shown.top = list.scrollTop; fill(); }, onpointerdown: grab, onpointermove: drag, onpointerup: drop, onpointercancel: drop }, note);
  return el(".library", {}, el(".row", {}, back, box, title), el(".row.ask", {}, el("p.why"), el("a.big.wake", { href: "https://open.spotify.com", target: "_blank", rel: "noopener" }, "Open Spotify")), tabs, list);
}

function row(l, song) {
  return el(".song", { "data-uri": song.uri }, el("i", {}, ico("queue")), el("div", {},
    el("button.what", { ariaLabel: [song.title, song.artist].filter(Boolean).join(", "), disabled: song.local && !l.group, onclick: () => playSong(l, song) }, cover(song.art), el("span", {}, el("b.one", {}, song.title), el("small.one", {}, song.artist))),
    likeable(song.uri) && heart(song.uri),
    !song.local && el("button", { ariaLabel: "Add to queue", onclick: () => addToQueue(song.uri) }, ico("queue"))));
}
function tile(group) {
  const inner = [cover(group.art), el("span.two", {}, group.title)];
  if (group.kind === "artist") return el(".list", {}, el("button.what", { ariaLabel: "Play " + group.title, onclick: (e) => playGroup(group, e) }, inner));
  return el(".list", {}, el("button.what", { onclick: (e) => openGroup(group, e) }, inner), round("Play " + group.title, "play", (e) => playGroup(group, e)));
}
const tools = (l) => el(".row.tools", {}, el("button.soft", { onclick: () => playAll(l) }, ico("play"), "Play"), el("button.soft", { onclick: () => shuffleAll(l) }, ico("shuffle"), "Shuffle play"));

function draw() {
  const l = view();
  if (!list || !l) return;
  back.ariaLabel = opened ? "Back" : "Now Playing";
  box.hidden = tabs.hidden = !!opened; title.hidden = !opened; title.textContent = opened?.group.title ?? "";
  for (const b of tabs.children) b.setAttribute("aria-pressed", !search && b.textContent === tab);
  const fresh = shown !== l;
  if (fresh) { shown = l; count = 0; list.replaceChildren(...(l.group ? [tools(l)] : []), note); }
  if (l.liked && !count && l.items.length) note.before(tools(l));
  // Only what is new is added, so a tap never lands on a row that was just replaced.
  const news = l.items.slice(count);
  note.before(...news.map((x) => (x.kind === "head" ? el("h3", {}, x.title) : x.kind === "song" ? row(l, x) : tile(x))));
  count = l.items.length;
  drawNote(l);
  if (fresh) list.scrollTop = l.top;
  if (news.length) { hearts(); mark(); askLikes(news.map((x) => x.uri)); }
  fill();
}
function drawNote(l) {
  const secret = l.group && l.trouble === "missing";
  const text = secret ? "Spotify does not let other apps show these songs. You can still play it." : l.trouble ? TEXT[l.trouble] ?? TEXT.other : l.items.length ? "" : l.next === null ? l.empty : "Loading";
  if (note.dataset.is === text && !l.trouble) return;
  note.dataset.is = text; note.hidden = !text; note.classList.toggle("trouble", !!l.trouble);
  note.replaceChildren(el("p", {}, text), l.trouble === "old" ? el("button.big", { onclick: logInAgain }, "Log in") : l.trouble && !secret ? el("button.soft", { onclick: () => { l.trouble = null; more(l); } }, "Try again") : "");
}
/** Loads the next part before the driver gets there. Never for a list nobody sees. */
function fill() {
  if (shown && browsing() && list.clientHeight && list.scrollHeight - list.clientHeight - list.scrollTop < 500) more(shown);
}
function mark() { for (const r of list.querySelectorAll(".song")) r.setAttribute("aria-current", r.dataset.uri === s.track?.uri); }

// ---------- Swiping a song to the right adds it to the queue ----------
const FAR = 60;
let pull = null;
function grab(e) {
  const song = e.isPrimary && e.target.closest(".song");
  pull = song && !song.dataset.uri.startsWith("spotify:local:") ? { song, x: e.clientX, y: e.clientY, dx: 0, on: false } : null;
}
function drag(e) {
  if (!pull) return;
  const dx = (pull.dx = e.clientX - pull.x), dy = Math.abs(e.clientY - pull.y);
  if (!pull.on) {
    if (dx < -10 || (dy > 10 && dy > Math.abs(dx) / 2)) return void (pull = null);
    if (dx < 12) return;
    pull.on = true;
    list.setPointerCapture(e.pointerId);
    pull.song.classList.add("pulled"); pull.song.querySelector(".down")?.classList.remove("down");
  }
  pull.song.classList.toggle("far", dx >= FAR);
  // Past the point where it counts it gets harder to pull.
  if (!calm.matches) pull.song.lastElementChild.style.transform = `translate3d(${Math.max(0, dx < FAR ? dx : FAR + (dx - FAR) / 3)}px,0,0)`;
}
function drop(e) {
  const p = pull;
  pull = null;
  if (!p?.on) return;
  hold(e);
  p.song.classList.remove("pulled", "far"); p.song.lastElementChild.style.transform = "";
  if (e.type === "pointerup" && p.dx >= FAR) addToQueue(p.song.dataset.uri);
}

/** What the player needs from here. */
export const library = {
  page, heart,
  open() { browse(true); if (opened || search) draw(); else choose(tab); },
  /** After every look at the player. */
  show() {
    const uri = likeable(s.track?.uri) ? s.track.uri : null;
    for (const b of document.querySelectorAll("#playing .heart, .player .heart")) { b.hidden = !uri; b.dataset.uri = uri ?? ""; }
    hearts();
    if (uri) askLikes([uri]);
    if (!list) return;
    if (s.track?.uri !== library.last && shown === lanes.Queue && browsing()) renew("Queue");
    library.last = s.track?.uri;
    mark(); fill();
  },
  /** Logged out: nothing of this person may stay. */
  forget() { clearTimeout(typing); lanes = {}; likes = new Map(); opened = search = wanted = shown = list = null; },
};
