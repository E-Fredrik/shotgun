// Uses the web version like a person would, in Safari's engine, at iPhone 13 size. Maps, search and routes are live.
// node e2e.mjs [name part]   Screenshots land in web-tests/shots.
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { webkit } from "playwright";

const root = new URL("..", import.meta.url).pathname, only = process.argv[2] ?? "";
// Own ports for each run, so several can run at once.
const PORT = 20000 + (process.pid % 10000) * 2, FAKE = PORT + 1, START = { latitude: -7.285, longitude: 112.6316, accuracy: 5 };
const helpers = [spawn("python3", [root + "e2e/fake_spotify.py", FAKE], { stdio: "ignore" })];
process.on("exit", () => helpers.forEach((h) => h.kill()));
mkdirSync(root + "web-tests/shots", { recursive: true });
const TYPES = { html: "text/html", css: "text/css", js: "text/javascript", mjs: "text/javascript", png: "image/png", webmanifest: "application/manifest+json" };
createServer(async (q, a) => {
  const url = new URL(q.url, "http://x"), file = url.pathname === "/" ? "index.html" : url.pathname.slice(1);
  try {
    let data = await readFile(root + "docs/" + file);
    // The page's security policy only allows the real Spotify. The music test may talk to the fake one.
    if (file === "index.html" && url.searchParams.has("spotify")) { const fake = url.searchParams.get("spotify"); data = data.toString().replaceAll("https://api.spotify.com", `https://api.spotify.com ${fake}`).replace("img-src", `img-src ${fake}`); }
    a.writeHead(200, { "Content-Type": TYPES[file.split(".").pop()] ?? "text/plain" }).end(data);
  } catch { a.writeHead(404).end(); }
}).listen(PORT, "127.0.0.1");
await new Promise((r) => setTimeout(r, 900));
const browser = await webkit.launch();
const { FIRESTORE_EMULATOR_HOST: STORE, FIREBASE_AUTH_EMULATOR_HOST: AUTH } = process.env, LOCAL = STORE && { "firestore.googleapis.com": `http://${STORE}`, "identitytoolkit.googleapis.com": `http://${AUTH}/identitytoolkit.googleapis.com`, "securetoken.googleapis.com": `http://${AUTH}/securetoken.googleapis.com` };
const CORS = { "access-control-allow-origin": "*", "access-control-allow-headers": "*", "access-control-allow-methods": "*" };
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const fake = (p) => fetch(`http://127.0.0.1:${FAKE}/test/${p}`).then((r) => r.json());

async function open({ landscape = true, query = "", permissions = ["geolocation"], saved = {} } = {}) {
  const size = landscape ? { width: 844, height: 390 } : { width: 390, height: 844 };
  const ctx = await browser.newContext({ viewport: size, deviceScaleFactor: 2, isMobile: true, hasTouch: true, geolocation: START, permissions, timezoneId: "Asia/Jakarta" });
  const page = await ctx.newPage(), errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  page.on("console", (m) => m.type() === "error" && !/Failed to load resource|WebGL|status of 4|AJAXError/.test(m.text()) && errors.push(m.text()));
  page.setDefaultTimeout(20000);
  // `npm run live`: accounts and friends on this computer, not on the real server.
  if (LOCAL) for (const [host, to] of Object.entries(LOCAL)) await page.route(`https://${host}/**`, async (r) => { const q = r.request(); if (q.method() === "OPTIONS") return r.fulfill({ status: 200, headers: CORS }); const a = await fetch(q.url().replace(`https://${host}`, to), { method: q.method(), headers: Object.fromEntries(["authorization", "content-type"].filter((h) => q.headers()[h]).map((h) => [h, q.headers()[h]])), body: q.postData() ?? undefined }).catch(() => null); return a ? r.fulfill({ status: a.status, headers: { ...CORS, "content-type": "application/json" }, body: await a.text() }) : r.abort(); });
  // The room an iPhone 13 keeps free for the notch and the home bar. Playwright's WebKit reports none.
  await page.addInitScript(() => document.addEventListener("DOMContentLoaded", () => document.head.append(Object.assign(document.createElement("style"), { textContent: "@media (orientation:landscape){:root{--l:47px;--r:47px;--b:21px}} @media (orientation:portrait){:root{--t:47px;--b:34px}}" }))));
  // After a reload this engine gives no more positions, so what was saved has to be there from the start.
  await page.addInitScript((all) => { for (const [k, v] of Object.entries(all)) if (!sessionStorage.getItem("saved." + k)) { sessionStorage.setItem("saved." + k, 1); localStorage.setItem("shotgun." + k, JSON.stringify(v)); } }, saved);
  await page.goto(`http://127.0.0.1:${PORT}/${query}`);
  return { ctx, page, errors, shot: (n) => page.screenshot({ path: `${root}web-tests/shots/${n}.png` }), done: async () => { assert.deepEqual(errors, []); await ctx.close(); } };
}
const button = (page, name) => page.getByRole("button", { name, exact: true });
async function pick(page, words) {
  await page.locator("#where").tap(); await page.locator("#query").fill(words);
  await page.locator("#results .place").first().tap();
}
/** Nothing may hang off the screen or be too small to hit. */
async function fits(page, where) {
  await page.waitForFunction(() => !document.body.classList.contains("turning"));
  const bad = await page.evaluate(() => [...document.querySelectorAll("button,a,input,h2,b,small")].filter((e) => e.checkVisibility({ visibilityProperty: true }) && !e.closest("#credit,.lists,#near,.scroll,#results,[data-extra]") && !(document.querySelector("dialog[open]") && !e.closest("dialog")))
    .map((e) => [e, e.getBoundingClientRect()]).filter(([e, r]) => r.width && (r.left < -1 || r.top < -1 || r.right > innerWidth + 1 || r.bottom > innerHeight + 1 || (/^(BUTTON|A)$/.test(e.tagName) && (r.height < 44 || r.width < 44))))
    .map(([e, r]) => `${e.tagName} ${e.ariaLabel || e.textContent.slice(0, 30)} ${[r.left, r.top, r.right, r.bottom].map(Math.round)}`));
  assert.deepEqual(bad, [], where);
  // Every button must really be the thing under the finger, near its edges too.
  const covered = await page.evaluate(() => [...document.querySelectorAll("button,a")].filter((e) => e.checkVisibility({ visibilityProperty: true }) && !e.disabled && !e.closest("[inert],#credit,.lists,#near,.scroll,#results,[data-extra]") && !(document.querySelector("dialog[open]") && !e.closest("dialog"))).filter((e) => {
    const r = e.getBoundingClientRect(); return [[.5, .5], [.5, .1], [.5, .9], [.15, .5], [.85, .5]].some(([x, y]) => !e.contains(document.elementFromPoint(r.left + r.width * x, r.top + r.height * y)));
  }).map((e) => e.ariaLabel || e.textContent));
  assert.deepEqual(covered, [], where + ": covered buttons");
  const out = await page.evaluate(() => [...document.querySelectorAll("#plan button, #plan a, #playing button")].filter((e) => e.checkVisibility({ visibilityProperty: true }) && !e.closest(".scroll, .stops")).filter((e) => { const r = e.getBoundingClientRect(), c = e.closest(".card").getBoundingClientRect(); return r.right > c.right + 1 || r.left < c.left - 1; }).map((e) => e.ariaLabel || e.textContent));
  assert.deepEqual(out, [], where + ": out of the card");
}

/** Like the car screen: the last button is the dashboard, there it shows all apps. */
async function allApps(page) { if (!await button(page, "All apps").count()) await button(page, "Dashboard").tap(); await button(page, "All apps").tap(); }
/** A note may cover no button of the page and not the car. */
async function noteClear(page, where) {
  const hit = await page.evaluate(() => { const toast = document.querySelector("#toast"), was = [toast.hidden, toast.textContent]; toast.hidden = false; toast.textContent = "Your iPhone may turn the screen off. Set Auto-Lock to Never while you drive";
    const t = toast.getBoundingClientRect(), hits = [...document.querySelectorAll("button,a,.pin")].filter((e) => e.checkVisibility({ visibilityProperty: true }) && !e.closest("[inert],#credit") && e.id !== "open-map").filter((e) => { const r = e.getBoundingClientRect(); return r.left < t.right && r.right > t.left && r.top < t.bottom && r.bottom > t.top; }).map((e) => e.ariaLabel || e.textContent || e.className);
    [toast.hidden, toast.textContent] = was; return hits; });
  assert.deepEqual(hit, [], where + ": a note covers");
}
/** A finger that moves sideways over the page. */
async function swipe(page, dx) { const { width, height } = page.viewportSize(), x = dx > 0 ? width * 0.1 : width * (width > height ? 0.33 : 0.9), y = height * (width > height ? 0.3 : 0.13); await page.mouse.move(x, y); await page.mouse.down(); for (let i = 1; i <= 8; i++) await page.mouse.move(x + dx * i / 8, y + i); await page.mouse.up(); await wait(450); await page.waitForFunction(() => !document.body.classList.contains("turning")); }
/** Round buttons need air: between each other and to the edge of their card. */
async function airy(page, where) {
  const tight = await page.evaluate(() => { const card = document.querySelector("#plan").getBoundingClientRect(), c = [...document.querySelectorAll("#quick .chip span")].map((e) => e.getBoundingClientRect());
    return [c.length, Math.min(...c.slice(1).map((x, i) => x.left - c[i].right)), c[0].left - card.left, card.right - c.at(-1).right]; });
  assert.equal(tight[0], 4); assert.ok(tight[1] >= 13 && tight[2] >= 14 && tight[3] >= 14, `${where}: cramped ${tight}`);
}
async function fillsScreen(page, where) { assert.deepEqual(await page.locator("#mapcard").evaluate((e) => { const r = e.getBoundingClientRect(); return [r.left, r.top, r.width - innerWidth, r.height - innerHeight]; }), [0, 0, 0, 0], where + ": the map fills the screen"); }

/** The driver must always see the car, all of it, inside the map. */
async function carVisible(page, where) {
  const covered = await page.evaluate(() => { const pin = document.querySelector(".pin"), r = pin.getBoundingClientRect(), m = document.querySelector("#mapcard").getBoundingClientRect();
    const spots = [[.5, .5], [.1, .5], [.9, .5], [.5, .1], [.5, .9]].map(([x, y]) => [r.left + r.width * x, r.top + r.height * y]);
    return spots.filter(([x, y]) => x < m.left || x > m.right || y < m.top || y > m.bottom || !pin.contains(document.elementsFromPoint(x, y).find((e) => e.id !== "open-map"))).length; });
  assert.equal(covered, 0, where + ": the car arrow is covered");
}
const options = (page) => button(page, "Trip options").tap();
/** TomTom, answered by the fake server. refused: true for a key that does not work now. */
const tomtom = (page, refused = (key) => !key.includes("good"), status = 403, jamsFor) => page.route("https://api.tomtom.com/**", async (r) => {
  const url = new URL(r.request().url()), headers = { "Access-Control-Allow-Origin": "*" };
  if (refused(url.searchParams.get("key"))) return r.fulfill({ status, headers, body: "" });
  if (url.pathname.endsWith("/incidentDetails")) return r.fulfill({ status: 200, contentType: "application/json", headers, body: JSON.stringify(jamsFor?.() ?? { incidents: [] }) });
  if (url.pathname.includes("/vector/")) return r.fulfill({ status: 200, contentType: "application/x-protobuf", headers, body: Buffer.from(await (await fetch(`http://127.0.0.1:${FAKE}${url.pathname}${url.search}`)).arrayBuffer()) });
  return r.fulfill({ status: 200, contentType: "image/png", headers, body: Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==", "base64") });
});
const onPage = (page) => page.evaluate(() => document.body.dataset.page);

const tests = {
  async "drive: search, go, follow, reroute, arrive"() {
    const { ctx, page, shot, done } = await open();
    await wait(4000); await shot("dash-idle"); await fits(page, "dashboard"); await airy(page, "dashboard");
    await button(page, "Open Maps").tap(); await wait(1200); await shot("drive-idle"); await fits(page, "maps"); await fillsScreen(page, "maps"); await airy(page, "maps"); assert.ok(!await page.locator("#playing").isVisible());
    await button(page, "Dashboard").tap(); await page.locator("#playing").waitFor(); await button(page, "Maps").tap(); await fillsScreen(page, "maps from the dock"); await button(page, "Dashboard").tap();
    await pick(page, "Bakso Jalil"); await button(page, "Go").waitFor(); assert.match(await page.locator("#sheet").innerText(), /Bakso Jalil[\s\S]*Taman Apsari/);
    await button(page, "Go").waitFor(); await wait(2500); await shot("drive-preview"); await fits(page, "preview");
    assert.equal(await onPage(page), "dash", "it stays on the dashboard"); assert.ok(!await page.locator("#playing").isVisible(), "the choice has the player's place");
    await button(page, "Close").tap(); await page.locator("#playing").waitFor();
    // Drive exactly the road the app was given.
    let road; page.on("response", async (r) => { if (r.url().includes("/route/v1/driving/") && r.ok()) road = dense((await r.json()).routes[0].geometry.coordinates); });
    await pick(page, "-7.2752, 112.6420");
    await button(page, "Go").dblclick();
    const turn = page.locator("#turn");
    await turn.waitFor(); await wait(1500); assert.equal(await onPage(page), "dash"); assert.ok(await page.locator("#playing").isVisible(), "the player is back"); await shot("drive-turn-dash"); await fits(page, "driving on the dashboard"); await carVisible(page, "start on the dashboard"); await button(page, "Open Maps").tap(); await wait(2500); await shot("drive-turn"); await fits(page, "driving"); await fillsScreen(page, "driving"); await carVisible(page, "start");
    await options(page); await wait(1300); await shot("drive-options"); await fits(page, "options"); await noteClear(page, "maps with options open"); await carVisible(page, "options open"); await options(page);
    const half = Math.floor(road.length / 2), seen = new Set();
    for (let i = 0; i < half; i += 2) { await ctx.setGeolocation({ longitude: road[i][0], latitude: road[i][1], accuracy: 5 }); await wait(120); seen.add(await turn.locator("span").first().textContent()); }
    assert.ok(seen.size >= 2, "instructions should change: " + [...seen]);
    await wait(1200); await shot("drive-moving"); assert.ok(Number(await page.locator("#speed b").textContent()) > 5, "the speed shows"); await carVisible(page, "moving"); assert.ok(await page.locator(".maplibregl-map").count());
    await button(page, "Music").tap(); await page.locator("#strip").waitFor(); await wait(500); await shot("drive-strip"); if (!await page.evaluate(() => document.body.hasAttribute("data-near"))) await fits(page, "music while driving"); await page.locator("#strip").tap();
    await button(page, "Dashboard").tap(); await wait(1500); await shot("dash-driving"); await fits(page, "dashboard driving"); await noteClear(page, "dashboard"); await carVisible(page, "dashboard"); await button(page, "Open Maps").tap();
    const first = road, off = [road[half][0] - 0.0027, road[half][1] - 0.0027];
    for (let k = 0; k < 5; k++) { await ctx.setGeolocation({ longitude: off[0], latitude: off[1] + k * 2e-5, accuracy: 5 }); await wait(250); }
    for (let n = 0; n < 60 && road === first; n++) await wait(250);
    assert.notEqual(road, first, "a new route after leaving the road"); await wait(1500); await shot("drive-rerouted"); await carVisible(page, "rerouted");
    for (const p of road) { await ctx.setGeolocation({ longitude: p[0], latitude: p[1], accuracy: 5 }); await wait(60); if (await page.getByText("You have arrived").isVisible()) break; }
    await page.getByText("You have arrived").waitFor(); await wait(800); await shot("drive-arrived"); await fits(page, "arrived");
    await button(page, "Done").tap(); await page.locator("#where").waitFor();
    await allApps(page); await button(page, "Find my car").waitFor(); await wait(500); await shot("drive-apps"); await fits(page, "apps");
    // Standing next to the car, and then from some streets away: on our own map, on foot.
    await button(page, "Find my car").tap(); await page.getByText("Your car is here").waitFor(); await button(page, "Done").tap();
    const parked = await page.evaluate(() => localStorage.getItem("shotgun.car")); await ctx.setGeolocation({ longitude: 112.6375, latitude: -7.2775, accuracy: 5 }); await wait(600);
    const foot = page.waitForRequest(/routed-foot/); await allApps(page); await button(page, "Find my car").tap(); await foot; await button(page, "Go").waitFor(); assert.equal(await onPage(page), "dash"); assert.match(await page.locator("#sheet").innerText(), /My car/); await wait(1500); await shot("drive-find-car"); await fits(page, "find my car");
    await button(page, "Go").tap(); await turn.waitFor(); await wait(1500); await carVisible(page, "on foot"); const [lng, lat] = JSON.parse(parked).at; await ctx.setGeolocation({ longitude: lng, latitude: lat, accuracy: 5 }); await page.getByText("Your car is here").waitFor(); assert.equal(await page.evaluate(() => localStorage.getItem("shotgun.car")), parked, "the parking spot stays"); assert.ok(!/My car/.test(await page.evaluate(() => localStorage.getItem("shotgun.recents"))), "no search place");
    await done();
  },
  async "places: home, refresh, portrait, nearby"() {
    const { page, shot, done } = await open({ landscape: false });
    await wait(3500); await shot("place-portrait-dash"); await fits(page, "portrait dashboard"); await airy(page, "portrait dashboard");
    await button(page, "Open Maps").tap(); await wait(1200); await shot("place-portrait-idle"); await fits(page, "portrait maps"); await fillsScreen(page, "portrait");
    await button(page, "Set Home").tap(); await page.locator("#query").fill("Pakuwon Mall"); await page.locator("#results .place").first().waitFor(); assert.match(await page.locator("#results .place .one").first().textContent(), /^Pakuwon Mall$/i); await shot("place-search"); await fits(page, "search");
    await page.locator("#results .place").first().tap(); await button(page, "Go to Home").waitFor();
    await page.reload(); await button(page, "Go to Home").tap();
    await button(page, "Go").waitFor(); await wait(2000); await shot("place-portrait-preview"); await fits(page, "portrait preview");
    await button(page, "Save this place").tap(); const link = await page.locator("#form").getByRole("link", { name: "Open the Google Maps app" }).getAttribute("href"); await button(page, "Add to Favourites").tap(); await button(page, "Save this place").tap(); await button(page, "Remove from Favourites").waitFor(); await page.locator("#form").getByRole("button", { name: "Close" }).tap();
    assert.match(link, /^https:\/\/www\.google\.com\/maps\/dir\/\?api=1&destination=-7\.\d+%2C112\.\d+&travelmode=driving&dir_action=navigate$/);
    await button(page, "Go").tap(); await page.locator("#turn").waitFor(); await wait(2000); assert.equal(await onPage(page), "dash"); await shot("place-portrait-driving-dash"); await fits(page, "portrait dashboard driving"); await carVisible(page, "portrait dashboard"); await button(page, "Open Maps").tap(); await wait(1500); await shot("place-portrait-driving"); await fits(page, "portrait driving"); await noteClear(page, "portrait driving"); await carVisible(page, "portrait");
    await page.setViewportSize({ width: 844, height: 390 }); await wait(1500); await shot("place-rotated"); await fits(page, "rotated"); await carVisible(page, "rotated");
    await page.setViewportSize({ width: 750, height: 331 }); await wait(1500); await shot("place-small"); await fits(page, "inside Safari with its bars"); await carVisible(page, "small");
    await button(page, "Dashboard").tap(); await wait(1200); await shot("place-small-dash"); await fits(page, "small dashboard"); await carVisible(page, "small dashboard"); await button(page, "Maps").tap(); await options(page); await wait(600); await fits(page, "small options");
    await button(page, "Turn voice off").tap(); await button(page, "Turn voice on").waitFor();
    await button(page, "End trip").dblclick(); await page.locator("#where").waitFor();
    if (await page.locator("#search").evaluate((d) => d.open)) await button(page, "Close search").tap();
    if (await page.locator("#form").evaluate((d) => d.open)) await button(page, "Close").tap();
    await page.locator("#where").tap(); await page.locator("#query").fill("pak"); await page.locator("#near").getByRole("button", { name: "Fuel" }).tap(); await page.locator("#results .place").first().waitFor(); await wait(900); await shot("place-fuel"); assert.match(await page.locator("#results").innerText(), /Shell|Pertamina|SPBU/); await fits(page, "fuel");
    await done();
  },
  async "stops: add before and during a trip, reach one, remove one"() {
    const { ctx, page, shot, done } = await open();
    let road; page.on("response", async (r) => { if (r.url().includes("/route/v1/driving/") && r.ok()) road = dense((await r.json()).routes[0].geometry.coordinates); });
    await pick(page, "-7.2752, 112.6420"); await button(page, "Go").waitFor();
    await button(page, "Add stop").tap(); await page.locator("#query").fill("-7.2829, 112.6505"); await page.locator("#results .place").first().tap();
    await button(page, "Remove -7.2829, 112.6505").waitFor(); await button(page, "Go").waitFor(); await wait(1200); await shot("stops-preview"); await fits(page, "stop preview");
    await button(page, "Save this place").tap(); assert.match(await page.locator("#form").getByRole("link", { name: "Open the Google Maps app" }).getAttribute("href"), /waypoints=-7\.2829%2C112\.6505/); await page.locator("#form").getByRole("button", { name: "Close" }).tap();
    await button(page, "Go").tap(); await page.locator("#turn").waitFor(); await wait(1200); await button(page, "Open Maps").tap(); await wait(1200); await shot("stops-driving"); await fits(page, "stop driving"); await carVisible(page, "with stops");
    await options(page); await button(page, "Add stop").tap(); await page.locator("#near").getByRole("button", { name: "Fuel" }).tap(); const fuel = await page.locator("#results .place .one").first().textContent(); await page.locator("#results .place").first().tap();
    await button(page, `Remove ${fuel}`).waitFor(); await page.waitForFunction(() => !document.querySelector("#turn b").textContent.includes("New route")); await wait(500); await shot("stops-two"); await fits(page, "two stops");
    await button(page, `Remove ${fuel}`).tap(); await button(page, `Remove ${fuel}`).waitFor({ state: "detached" });
    const before = road; for (let n = 0; n < 40 && road === before; n++) await wait(200); await wait(800);
    for (const p of road) { await ctx.setGeolocation({ longitude: p[0], latitude: p[1], accuracy: 5 }); await wait(35); if (!await button(page, "Remove -7.2829, 112.6505").count()) break; }
    assert.equal(await button(page, "Remove -7.2829, 112.6505").count(), 0, "the stop is behind us"); assert.ok(await page.locator("#turn").isVisible(), "and the trip goes on");
    await done();
  },
  async "traffic: the second TomTom key takes over"() {
    const { page, shot, done } = await open(); let out = false;
    await tomtom(page, (key) => out && key.includes("good-one"), 429);
    const keys = async () => { await page.locator('[aria-label="Dashboard"]:visible').first().tap(); await button(page, "All apps").tap(); await button(page, "Settings").tap(); await page.getByText("Traffic keys").tap(); };
    await wait(2500); await button(page, "Open Maps").tap(); await button(page, "Traffic").tap();
    await page.getByLabel("TomTom key", { exact: true }).fill("good-one-0123456789"); await button(page, "Save TomTom key").tap(); await wait(1500);
    await keys(); const second = page.getByLabel("Second TomTom key", { exact: true });
    await second.fill("good-one-0123456789"); await button(page, "Save Second TomTom key").tap(); await page.getByText("already saved").waitFor();
    out = true; const asked = page.waitForRequest(/key=good-two/); await second.fill("good-two-0123456789"); await button(page, "Save Second TomTom key").tap(); await page.locator('[aria-label="Dashboard"]:visible').first().tap(); await wait(800); await button(page, "Open Maps").tap(); await button(page, "Zoom in").tap(); await asked; await page.getByText("The other one takes over").waitFor(); await wait(1500);
    await keys(); await page.getByText(/^Key 1: [1-9].*refuses it now/).waitFor(); await page.getByText(/^Key 2: [1-9].*In use now/).waitFor(); await shot("traffic-two-keys"); await fits(page, "two keys");
    assert.ok(await page.evaluate(() => localStorage.getItem("shotgun.tomtom")), "a used up key stays");
    await done();
  },
  async "traffic: the route takes its colours"() {
    const { ctx, page, shot, done } = await open(); let way = [];
    page.on("response", async (r) => { if (r.url().includes("/route/v1/driving/") && r.ok()) way = (await r.json()).routes[0].geometry.coordinates; });
    // A jam of six minutes on the middle of the route itself, and one on the other side of the road.
    await tomtom(page, undefined, undefined, () => { const some = way.slice(Math.floor(way.length / 3), Math.floor(way.length / 3) + 5), jam = (delay, coordinates) => ({ geometry: { type: "LineString", coordinates }, properties: { iconCategory: 6, magnitudeOfDelay: 3, delay } }); return { incidents: some.length > 1 ? [jam(360, some), jam(6000, [...some].reverse())] : [] }; });
    /** How many points of the picture have a colour of the route. The picture is read in the page, Node has no decoder. */
    const seen = async () => page.evaluate(async (data) => {
      const image = new Image(); image.src = "data:image/png;base64," + data; await image.decode();
      const c = Object.assign(document.createElement("canvas"), { width: 844, height: 390 }).getContext("2d"); c.imageSmoothingEnabled = false; c.drawImage(image, 0, 0, 844, 390);
      const px = c.getImageData(0, 0, 844, 390).data, at = (x, y) => px.subarray((y * 844 + x) * 4, (y * 844 + x) * 4 + 3);
      const like = (p, [r, g, b]) => Math.abs(p[0] - r) + Math.abs(p[1] - g) + Math.abs(p[2] - b) < 40, out = { blue: 0, slow: 0 };
      // Next to the dark blue edge, so the thin lines of other roads do not count.
      for (let y = 8; y < 382; y++) for (let x = 8; x < 836; x++) {
        const p = at(x, y), blue = like(p, [30, 139, 255]), slow = [[255, 199, 51], [242, 69, 56], [158, 23, 23]].some((q) => like(p, q));
        if ((blue || slow) && [[6, 0], [-6, 0], [0, 6], [0, -6], [4, 4], [-4, -4], [4, -4], [-4, 4]].some(([i, j]) => like(at(x + i, y + j), [10, 79, 174]))) out[blue ? "blue" : "slow"]++;
      }
      return out;
    }, (await page.screenshot()).toString("base64"));
    await wait(2500); await pick(page, "-7.2752, 112.6420"); await button(page, "Go").waitFor(); await wait(2500); await shot("route-blue");
    const before = await seen(); assert.ok(before.blue > 60 && before.slow < 12, `without a key it is blue: ${JSON.stringify(before)}`);
    await page.evaluate(() => localStorage.setItem("shotgun.tomtom", '"good-bands-0123456789"')); await page.reload(); await wait(3000);
    await pick(page, "-7.2752, 112.6420"); await button(page, "Go").waitFor(); await wait(4000); await shot("route-colours-preview"); const choosing = await seen(); assert.ok(choosing.slow > 40, JSON.stringify(choosing));
    await button(page, "Go").tap(); await page.locator("#turn").waitFor(); await wait(3000); await shot("route-colours-dash"); await carVisible(page, "colours");
    await button(page, "Open Maps").tap(); await button(page, "Zoom out").tap(); await button(page, "Zoom out").tap(); await wait(3500); await shot("route-colours-maps"); const driving = await seen(); assert.ok(driving.slow > 40, JSON.stringify(driving));
    assert.match(await page.locator("#trip .facts").innerText(), /\+\d+\s*min jams/, "the jams on the way are counted");
    await button(page, "Show Google Maps").tap(); await wait(5000); await shot("route-colours-google"); const google = await seen(); assert.ok(google.slow > 40, `on Google's map: ${JSON.stringify(google)}`); await button(page, "Show Shotgun's map").tap(); await wait(2500);
    await button(page, "Traffic").tap(); await wait(1500); const off = await seen(); assert.ok(off.blue > 40 && off.slow < 12, `switched off it is blue again: ${JSON.stringify(off)}`);
    await done();
  },
  async "smooth: the car glides between two positions"() {
    const { ctx, page, shot, done } = await open(); let road;
    page.on("response", async (r) => { if (r.url().includes("/route/v1/driving/") && r.ok()) road = dense((await r.json()).routes[0].geometry.coordinates); });
    await wait(2500); await pick(page, "-7.2752, 112.6420"); await button(page, "Go").waitFor(); await button(page, "Go").tap(); await page.locator("#turn").waitFor(); await wait(1500);
    /** Drives with one position a second, like a phone, and notes in every frame where the car stands and where the flag is, seen from the car. */
    const drive = async (from, seconds) => {
      const notes = page.evaluate((ms) => new Promise((ready) => { const out = [], end = performance.now() + ms, mid = (q) => { const m = new DOMMatrix(getComputedStyle(document.querySelector(q)).transform); return [m.e, m.f]; };
        const look = () => { const car = mid(".maplibregl-marker.pin"), flag = mid(".maplibregl-marker:not(.pin, .road, .me, .stop-mark)"); out.push([car[0], car[1], flag[0] - car[0], flag[1] - car[1], performance.now()]); performance.now() < end ? requestAnimationFrame(look) : ready(out); }; look(); }), seconds * 1000);
      let at = from; for (let n = 0; n < seconds; n++) { at = from + n * 3; await ctx.setGeolocation({ longitude: road[at][0], latitude: road[at][1], accuracy: 5 }); await wait(1000); }
      return [at, (await notes).slice(90)];
    };
    /** The largest step of one frame, against the usual one, and how many frames stood still. */
    const judge = (list, i, j) => { // A picture that comes late, on a busy computer, makes a longer step at the same speed.
      const late = (n) => Math.max(1, (list[n + 1][4] - list[n][4]) / 16.7), steps = list.slice(1).map((p, n) => Math.hypot(p[i] - list[n][i], p[j] - list[n][j]) / late(n)), sorted = [...steps].sort((a, b) => a - b); return { frames: steps.length, slowest: Math.round(Math.max(...steps.map((_, n) => late(n))) * 16.7), way: +steps.reduce((a, b) => a + b, 0).toFixed(1), usual: +sorted[sorted.length >> 1].toFixed(2), largest: +sorted.at(-1).toFixed(2), still: +(steps.filter((s) => s < 0.01).length / steps.length).toFixed(2) }; };
    await button(page, "Show Google Maps").tap(); await wait(2500); let [at, notes] = await drive(6, 9); const flag = judge(notes, 2, 3), car = judge(notes, 0, 1); console.log("following: the map", flag, "the car", car);
    await page.mouse.move(640, 220); await page.mouse.down(); for (let i = 1; i <= 12; i++) { await page.mouse.move(640 - i * 2, 220); await wait(110); } assert.ok(await button(page, "Centre the map on me").isVisible(), "it does not go back under the finger"); await page.mouse.up(); await button(page, "Centre the map on me").waitFor();
    [at, notes] = await drive(at + 3, 8); const alone = judge(notes, 0, 1); console.log("map held still: the car", alone); await shot("smooth");
    assert.ok(flag.still < 0.1 && flag.largest < flag.usual * 6, `the map glides: ${JSON.stringify(flag)}`); assert.ok(car.largest < 3, `the car stays in its place on the screen: ${JSON.stringify(car)}`);
    assert.ok(alone.way > 20 && alone.still < 0.1 && alone.largest < 5, `the car glides: ${JSON.stringify(alone)}`);
    await done();
  },
  async "google: its map under our route, together under the finger"() {
    const { ctx, page, shot, done } = await open(); await wait(2500); const frames = page.locator("#google iframe");
    await button(page, "Show Google Maps").tap(); await page.waitForFunction(() => document.querySelector("#google iframe")?.style.opacity === "1"); await wait(1500); await shot("google-dash"); await fits(page, "google on the dashboard");
    assert.match(await frames.first().getAttribute("src"), /^https:\/\/maps\.google\.com\/maps\?ll=-7\.28\d+,112\.63\d+&z=16&output=embed$/);
    await button(page, "Open Maps").tap(); await wait(2500); await shot("google-maps"); await fits(page, "google maps");
    /** Where our own dot stands in Google's picture: it must be the spot the dot stands on, at any moment. */
    const off = () => page.evaluate(() => { const f = [...document.querySelectorAll("#google iframe")].find((e) => e.style.opacity === "1"), r = f.getBoundingClientRect(), [lat, lng, z] = f.src.match(/ll=([-\d.]+),([-\d.]+)&z=(\d+)/).slice(1).map(Number), size = 256 * 2 ** z * r.width / parseFloat(f.style.width);
      const world = (la, ln) => [(ln + 180) / 360 * size, (0.5 - Math.log((1 + Math.sin(la * Math.PI / 180)) / (1 - Math.sin(la * Math.PI / 180))) / (4 * Math.PI)) * size], a = world(lat, lng), b = world(-7.285, 112.6316), m = document.querySelector(".me, .pin").getBoundingClientRect();
      return Math.hypot(r.left + r.width / 2 + b[0] - a[0] - (m.left + m.width / 2), r.top + r.height / 2 + b[1] - a[1] - (m.top + m.height / 2)); });
    assert.ok(await off() < 3, `at rest: ${await off()}`);
    await page.mouse.move(650, 250); await page.mouse.down(); for (let i = 1; i <= 12; i++) { await page.mouse.move(650 - i * 9, 250 + i * 3); await wait(16); if (i % 4 === 0) assert.ok(await off() < 6, `while dragging: ${await off()}`); } await wait(150); await page.mouse.up(); await wait(300); assert.ok(await off() < 3, "after the drag"); await button(page, "Centre the map on me").waitFor();
    for (let i = 0; i < 3; i++) { await button(page, "Zoom out").tap(); await wait(90); assert.ok(await off() < 12, `while zooming: ${await off()}`); await wait(400); } await wait(2500); assert.ok(await off() < 3, "after zooming"); assert.ok(await frames.count() <= 2, "old pictures are gone"); await shot("google-far"); await button(page, "Centre the map on me").tap();
    await pick(page, "Bakso Jalil"); await button(page, "Go with Google").waitFor(); await page.locator("#choice.ready").waitFor(); await wait(2500); await shot("google-choice"); await fits(page, "google choice");
    assert.match(await page.locator("#choice iframe").getAttribute("src"), /saddr=-7\.285000,112\.631600&daddr=-7\.26\d+,112\.74\d+&dirflg=d&layer=t&output=embed/);
    await button(page, "Go with Google").tap(); await page.locator("#turn").waitFor(); assert.equal(await page.locator("#choice iframe").count(), 0); await wait(3500); await shot("google-driving"); await carVisible(page, "google driving"); await fits(page, "google driving");
    await button(page, "Dashboard").tap(); await wait(2500); await shot("google-driving-dash"); await carVisible(page, "google dashboard"); await fits(page, "google dashboard driving");
    await page.reload(); await page.waitForFunction(() => document.querySelector("#google iframe")?.style.opacity === "1"); await button(page, "Show Shotgun's map").tap(); await wait(800); assert.equal(await frames.count(), 0); await shot("google-off"); await done();
  },
  async "rest: nothing burns in"() {
    const { page, shot, done } = await open({ query: "?quickrest" }); await wait(600);
    const spots = new Set(); for (let i = 0; i < 10; i++) { spots.add(JSON.stringify(await page.evaluate(() => ["#dock", "#plan", "#mapcard"].map((q) => { const r = document.querySelector(q).getBoundingClientRect(); return [r.left, r.top, r.width, r.height].map(Math.round); })))); await wait(420); }
    assert.ok(spots.size > 2, "everything moves a little"); const sizes = new Set([...spots].map((s) => JSON.stringify(JSON.parse(s).map((r) => r.slice(2))))); assert.equal(sizes.size, 1, "but nothing changes its size: " + [...sizes]);
    await page.waitForFunction(() => document.body.dataset.rest === "all", null, { timeout: 15000 }); await wait(2200); await shot("rest-all");
    await button(page, "Phone").tap(); assert.equal(await onPage(page), "calls", "the waking touch is a normal touch"); assert.notEqual(await page.evaluate(() => document.body.dataset.rest), "all");
    await done();
  },
  async "back to the dashboard: the big page shrinks into its card"() {
    const { page, shot, done } = await open(); await wait(3000);
    assert.ok(await page.evaluate(() => !!document.startViewTransition), "this browser can do it");
    for (const [name, card] of [["Maps", "#mapcard"], ["Music", "#playing"], ["Phone", null]]) {
      await button(page, name).tap(); await wait(1200);
      // Follows the picture on its way: from the whole screen into the card, never growing again.
      await page.evaluate(() => { window.way = []; const look = () => { const a = document.getAnimations().filter((x) => x.effect.pseudoElement === "::view-transition-group(big)"); if (a.length) way.push(parseFloat(getComputedStyle(document.documentElement, "::view-transition-group(big)").width)); if (document.body.dataset.leaving || !way.done) requestAnimationFrame(look); }; look(); });
      await button(page, "Dashboard").tap(); if (name !== "Phone") { await wait(130); await shot(`leaving-${name.toLowerCase()}`); }
      await page.waitForFunction(() => !document.body.dataset.leaving); const way = await page.evaluate(() => { way.done = true; return [...way]; });
      assert.equal(await onPage(page), "dash"); await fits(page, "after " + name);
      if (card) { const end = (await page.locator(card).boundingBox()).width; assert.ok(way.length > 4, `${name}: seen moving ${way.length} times`); assert.ok(way.every((w, i) => !i || w <= way[i - 1] + 1), `${name}: ${way.map(Math.round)}`); assert.ok(Math.abs(way.at(-1) - end) < end * 0.1, `${name}: ends in the card, ${way.at(-1)} and ${end}`); }
    }
    // Faster than the animation: the last button wins.
    await page.evaluate(async () => { const tap = (n) => document.querySelector(`#dock [aria-label="${n}"]`).click(); for (let i = 0; i < 5; i++) { tap("Maps"); tap("Dashboard"); tap("Music"); await new Promise((r) => setTimeout(r, i * 40)); tap("Dashboard"); tap("Maps"); } });
    await wait(1500); assert.equal(await onPage(page), "drive"); assert.equal(await page.evaluate(() => document.body.dataset.leaving), undefined); await fillsScreen(page, "after fast taps"); await fits(page, "after fast taps");
    await page.emulateMedia({ reducedMotion: "reduce" }); await button(page, "Dashboard").tap(); assert.equal(await onPage(page), "dash", "at once without motion");
    await done();
  },
  async "weather: on the dashboard, storm, choosing, driving, no connection"() {
    const { ctx, page, shot, done } = await open(), asked = [], badge = page.locator("#weather"), says = page.locator("#weather [role=img]");
    let mode = "ok"; const headers = { "Access-Control-Allow-Origin": "*" };
    await page.route("https://api.open-meteo.com/**", (r) => { asked.push(r.request().url()); if (mode === "off") return r.abort();
      if (mode !== "ok" && mode !== "storm") return r.fulfill({ status: 200, headers, body: mode });
      const hour = Math.floor(Date.now() / 3600000) * 3600, storm = mode === "storm";
      return r.fulfill({ status: 200, contentType: "application/json", headers, body: JSON.stringify({ current: { temperature_2m: 30.4, weather_code: 2, is_day: 1 }, hourly: { time: [0, 1, 2, 3].map((n) => hour + 3600 * n), temperature_2m: [30, 29.2, 29.2, 28], weather_code: storm ? [0, 95, 95, 0] : [95, 1, 1, 95], is_day: [1, 1, 1, 1], precipitation_probability: storm ? [100, 80, 100, 100] : [100, 0, 0, 100] } }) }); });
    const over = () => page.evaluate(() => { const w = document.querySelector("#weather").getBoundingClientRect(), m = document.querySelector("#mapcard").getBoundingClientRect();
      return [...document.querySelectorAll("#speed, #which, #tools button, #trip, .pin, .me")].filter((e) => e.checkVisibility()).filter((e) => { const r = e.getBoundingClientRect(); return r.left < w.right && r.right > w.left && r.top < w.bottom && r.bottom > w.top; }).map((e) => e.id || e.className).concat(w.bottom > m.bottom ? ["off the map"] : []); });
    const clear = async (where) => { await badge.waitFor(); assert.deepEqual(await over(), [], where + ": the weather lies over"); await fits(page, where); };
    await page.reload(); await badge.waitFor(); await wait(1500);
    assert.equal(await says.getAttribute("aria-label"), "Weather now: Partly cloudy, 30 degrees. Next hour: Clear, 29 degrees, 0 percent chance of rain"); assert.doesNotMatch(await badge.innerText(), /%/);
    assert.match(asked[0], /latitude=-7\.2[89]&longitude=112\.63&/, "only about where"); assert.equal(await badge.getByRole("link").getAttribute("href"), "https://open-meteo.com/");
    await clear("weather"); await shot("weather");
    mode = "storm"; await page.reload(); await badge.getByText("80% rain").or(badge.getByText("100% rain")).waitFor(); assert.match(await says.getAttribute("aria-label"), /Next hour: Thunderstorm, 29 degrees/); await wait(1500); await clear("storm"); await shot("weather-storm");
    // Never over the choice of a route, and not in Maps.
    await button(page, "Open Maps").tap(); await badge.waitFor({ state: "hidden" }); await button(page, "Dashboard").tap(); await badge.waitFor();
    await pick(page, "-7.2752, 112.6420"); await button(page, "Go").waitFor(); assert.equal(await badge.isVisible(), false, "hidden while choosing"); await button(page, "Go").tap(); await page.locator("#turn").waitFor(); await wait(1500); await clear("weather driving"); await carVisible(page, "weather driving"); await shot("weather-driving");
    for (const [w, h, room] of [[390, 844, true], [375, 667, false], [320, 568, false], [844, 330, true], [667, 320, true], [568, 320, false]]) { await page.setViewportSize({ width: w, height: h }); await wait(1200); await shot(`weather-${w}x${h}`); assert.equal(await badge.isVisible(), room, `weather ${w}x${h}`); if (!room) continue; assert.deepEqual(await over(), [], `weather ${w}x${h}`); await carVisible(page, `weather ${w}x${h}`); }
    await page.setViewportSize({ width: 844, height: 390 }); await wait(800); await badge.waitFor();
    // Nonsense and no connection show nothing, and the next try brings it back.
    for (const bad of ["<html>", "{}", "null", '{"error":true}']) { mode = bad; const n = asked.length; await page.reload(); for (let i = 0; i < 50 && asked.length === n; i++) await wait(200); await wait(300); assert.equal(await badge.isVisible(), false, bad); }
    mode = "off"; await page.clock.install(); await page.reload(); await wait(2500); assert.equal(await badge.isVisible(), false, "offline"); mode = "ok"; await page.clock.runFor(21000); await badge.waitFor();
    // Fresh: not asked again. After 15 minutes: again. Old without a connection: gone. Another town: again.
    let n = asked.length; await page.clock.runFor(60000); assert.equal(asked.length, n, "still fresh");
    mode = "off"; await page.clock.runFor(860000); assert.ok(asked.length > n, "asked again after 15 minutes"); assert.ok(await badge.isVisible(), "the last one stays a while");
    await page.clock.runFor(960000); assert.equal(await badge.isVisible(), false, "too old");
    mode = "ok"; await page.clock.runFor(21000); await badge.waitFor(); await done();
    // Another town, seen when the driver comes back to Shotgun. A page of its own: after a reload Playwright's WebKit gives no new positions.
    const far = await open(), back = () => far.page.evaluate(() => document.dispatchEvent(new Event("visibilitychange"))); let calls = 0;
    await far.page.locator("#weather").waitFor(); far.page.on("request", (r) => r.url().includes("open-meteo") && calls++);
    await far.ctx.setGeolocation({ longitude: 112.64, latitude: -7.3, accuracy: 5 }); await wait(1000); await back(); await wait(500); assert.equal(calls, 0, "a short way asks nothing");
    const town = far.page.waitForRequest(/open-meteo.*latitude=-7\.45/); await far.ctx.setGeolocation({ longitude: 112.75, latitude: -7.45, accuracy: 5 }); await wait(1000); await back(); await town;
    await far.done();
  },
  async "traffic: key, wrong key, without key"() {
    const { page, shot, done } = await open();
    await tomtom(page);
    await wait(2500); await button(page, "Open Maps").tap(); await button(page, "Traffic").tap(); await shot("traffic-setup"); await fits(page, "traffic");
    assert.match(await page.getByRole("link", { name: /Open traffic/ }).getAttribute("href"), /layer=traffic/);
    await button(page, "Save TomTom key").tap(); await page.getByText("does not look like").waitFor();
    const asked = page.waitForRequest(/orbis\/traffic\/flow\/vector\/tile\/\d+\/\d+\/\d+\?apiVersion=2.*key=good/);
    await page.getByLabel("TomTom key", { exact: true }).fill("good-key-0123456789"); await button(page, "Save TomTom key").tap(); await asked;
    assert.equal(await button(page, "Traffic").getAttribute("aria-pressed"), "true"); await button(page, "Traffic").tap(); assert.equal(await button(page, "Traffic").getAttribute("aria-pressed"), "false");
    await page.evaluate(() => localStorage.setItem("shotgun.tomtom", '"bad-key-0123456789"')); await button(page, "Traffic").tap(); await page.getByText("did not accept that key").waitFor(); assert.equal(await page.evaluate(() => localStorage.getItem("shotgun.tomtom")), null);
    await done();
  },
  async "traffic: one button on the dashboard and in Maps, on both maps"() {
    for (const landscape of [true, false]) {
      const { ctx, page, shot, done } = await open({ landscape }), name = landscape ? "wide" : "upright", on = () => button(page, "Traffic").getAttribute("aria-pressed"); await tomtom(page);
      await wait(1500); assert.equal(await on(), "false", "nothing to show without a key"); await button(page, "Traffic").tap(); await page.getByLabel("TomTom key", { exact: true }).waitFor(); await button(page, "Close").tap();
      await page.evaluate(() => localStorage.setItem("shotgun.tomtom", '"good-bands-0123456789"')); await page.reload(); await wait(3500);
      for (const google of [false, true]) {
        if (google) { await button(page, "Show Google Maps").tap(); await wait(1500); }
        await fits(page, `${name} dashboard`); assert.equal(await on(), "true"); await shot(`traffic-button-${name}-${google ? "google" : "own"}`);
        await button(page, "Traffic").tap(); assert.equal(await on(), "false"); assert.equal(await onPage(page), "dash", "it does not open Maps");
        await button(page, "Open Maps").tap(); await wait(1200); await fits(page, `${name} maps`); assert.equal(await on(), "false", "the same in Maps"); await shot(`traffic-button-${name}-${google ? "google" : "own"}-maps`);
        await button(page, "Traffic").dblclick(); assert.equal(await on(), "false", "twice is as before"); await button(page, "Traffic").tap(); assert.equal(await on(), "true"); await button(page, "Dashboard").tap(); await wait(900);
      }
      // Google's own colours on the choice of the route go too, and it is remembered.
      await pick(page, "-7.2752, 112.6420"); await button(page, "Go with Google").waitFor(); const src = () => page.locator("#choice iframe").getAttribute("src"); assert.match(await src(), /layer=t/); await button(page, "Traffic").tap(); await wait(300); assert.doesNotMatch(await src(), /layer=t/);
      await button(page, "Go with Google").tap(); await page.locator("#turn").waitFor(); await wait(1500); await ctx.setGeolocation({ ...START, latitude: START.latitude + 1e-4 }); await page.mouse.move(landscape ? 640 : 200, landscape ? 200 : 420); await page.mouse.down(); for (let i = 1; i < 8; i++) { await page.mouse.move((landscape ? 640 : 200) + i * 4, landscape ? 200 : 420); await wait(16); } await page.mouse.up(); await button(page, "Centre the map on me").waitFor();
      await fits(page, `${name} driving, moved`); await shot(`traffic-button-${name}-driving`); await page.reload(); await wait(2500); assert.equal(await on(), "false", "remembered"); await done();
    }
  },
  async "traffic from HERE: key, limit, refused"() {
    const { page, shot, done } = await open();
    const png = Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==", "base64"), seen = [];
    await page.route("https://traffic.maps.hereapi.com/**", (r) => { seen.push(r.request().url()); return r.fulfill(r.request().url().includes("good") ? { status: 200, contentType: "image/png", headers: { "Access-Control-Allow-Origin": "*" }, body: png } : { status: 401, headers: { "Access-Control-Allow-Origin": "*" }, body: "{}" }); });
    const saved = () => page.evaluate(() => JSON.parse(localStorage.getItem("shotgun.here"))), name = page.locator("#here");
    await wait(2500); await button(page, "Open Maps").tap(); assert.equal(await name.isVisible(), false);
    await button(page, "Traffic").tap(); await button(page, "Save HERE key").tap(); await page.getByText("does not look like a HERE key").waitFor(); await shot("traffic-here-setup"); await fits(page, "traffic keys");
    await page.getByLabel("HERE key", { exact: true }).fill("good-key-0123456789"); await button(page, "Save HERE key").tap();
    for (let n = 0; n < 40 && !seen.length; n++) await wait(200);
    assert.match(seen[0], /\/v3\/flow\/mc\/\d+\/\d+\/\d+\/png8\?apiKey=good/); await wait(1500);
    assert.equal(await button(page, "Traffic").getAttribute("aria-pressed"), "true"); assert.match(await name.textContent(), /© 20\d\d HERE/); assert.ok(await name.isVisible()); await shot("traffic-here");
    assert.equal(await page.evaluate(() => JSON.parse(localStorage.getItem("shotgun.hereUsed")).n), seen.length, "every picture counts");
    // At the limit nothing more is asked, and the button offers the keys again.
    await page.evaluate(() => { const c = JSON.parse(localStorage.getItem("shotgun.hereUsed")); c.n = 28000; localStorage.setItem("shotgun.hereUsed", JSON.stringify(c)); });
    await button(page, "Traffic").tap(); await page.getByLabel("HERE key", { exact: true }).waitFor(); assert.equal(await saved(), "good-key-0123456789"); await button(page, "Close").tap();
    await page.evaluate(() => { localStorage.removeItem("shotgun.hereUsed"); localStorage.setItem("shotgun.here", '"bad-key-0123456789"'); });
    await page.reload(); await page.getByText("HERE did not accept that key").waitFor(); assert.equal(await saved(), null);
    // The browser hides the reason when the service does not allow reading it.
    await page.unroute("https://traffic.maps.hereapi.com/**"); await page.route("https://traffic.maps.hereapi.com/**", (r) => r.abort());
    await page.evaluate(() => localStorage.setItem("shotgun.here", '"some-key-0123456789"')); await page.reload();
    await page.getByText("traffic did not load").waitFor(); assert.equal(await saved(), "some-key-0123456789", "it could also be the connection");
    await done();
  },
  async "sharing: a new person starts without anybody's keys, and can erase everything"() {
    const { page, shot, done } = await open();
    const asked = []; page.on("request", (r) => asked.push(r.url())); await page.route(/tomtom\.com|hereapi\.com|spotify\.com/, (r) => r.abort());
    await page.reload(); await wait(3500);
    assert.deepEqual(await page.evaluate(() => Object.keys(localStorage).filter((k) => /tomtom|here$|spotify/.test(k))), [], "nothing is prefilled");
    assert.deepEqual(asked.filter((u) => /[?&](key|apiKey)=|tomtom|hereapi|api\.spotify|accounts\.spotify/.test(u)), [], "and no key is sent");
    await page.evaluate(() => { for (const [k, v] of [["tomtom", "good-key-0123456789"], ["here", "good-key-0123456789"], ["spotify.id", "abc"], ["spotify.refresh", "secret"], ["home", { name: "Home", at: [112.6, -7.2] }]]) localStorage.setItem("shotgun." + k, JSON.stringify(v)); localStorage.setItem("other-app", "stays"); });
    await page.reload(); await wait(1500); await button(page, "Dashboard").tap().catch(() => {}); await button(page, "All apps").tap(); await button(page, "Settings").tap();
    await page.getByText("Shotgun never sees them").waitFor(); await shot("sharing-settings");
    const erase = page.getByRole("button", { name: /Erase everything on this phone/ }); await erase.tap(); await shot("sharing-erase"); await button(page, "Keep").tap();
    assert.ok(await page.evaluate(() => localStorage.getItem("shotgun.tomtom")), "Keep keeps");
    if (await button(page, "Settings").isVisible()) await button(page, "Settings").tap();
    await erase.tap(); await Promise.all([page.waitForEvent("load"), button(page, "Erase").tap()]); await wait(800);
    assert.deepEqual(await page.evaluate(() => Object.keys(localStorage).filter((k) => /tomtom|here$|spotify|home/.test(k))), []); assert.equal(await page.evaluate(() => localStorage.getItem("other-app")), "stays");
    await done();
  },
  async "screen: stays on, also when iOS refuses at first"() {
    const { page, shot, done } = await open();
    await page.evaluate(() => {
      window.asks = 0; window.refuse = true;
      const wakeLock = { request: async () => { window.asks++; if (window.refuse) throw new DOMException("no", "NotAllowedError"); const l = new EventTarget(); l.released = false; l.drop = () => { l.released = true; l.dispatchEvent(new Event("release")); }; return (window.held = l); } };
      Object.defineProperty(navigator, "wakeLock", { value: wakeLock, configurable: true });
    });
    await page.evaluate(() => { window.dispatchEvent(new Event("focus")); });
    await page.getByText("Tap the screen once").waitFor({ timeout: 12000 }); await shot("screen-tap");
    await page.evaluate(() => (window.refuse = false)); await button(page, "Open Maps").tap();
    await page.waitForFunction(() => window.held && !window.held.released); await page.getByText("Tap the screen once").waitFor({ state: "hidden" });
    // iOS drops it by itself: it must come back without a touch.
    await page.evaluate(() => { window.first = window.held; window.held.drop(); });
    await page.waitForFunction(() => window.held !== window.first && !window.held.released, null, { timeout: 4000 });
    await done();
  },
  async "lost: no GPS while driving, then back"() {
    const { ctx, page, shot, done } = await open();
    await pick(page, "Pakuwon Mall"); await button(page, "Go").tap(); await page.locator("#turn").waitFor();
    assert.doesNotMatch(await page.locator("#turn b").textContent(), /GPS/);
    await page.locator("#turn b", { hasText: "No GPS signal" }).waitFor({ timeout: 16000 }); await shot("lost-gps"); await fits(page, "no GPS");
    await ctx.setGeolocation({ ...START, latitude: START.latitude + 1e-5 }); await page.locator("#turn b", { hasText: / m$/ }).waitFor();
    await done();
  },
  async "odd searches, no road, no signal"() {
    const { ctx, page, shot, done } = await open();
    await page.locator("#where").tap();
    await page.locator("#query").fill("<img src=x onerror=alert(1)> 🚗🚗"); await page.locator("#results").getByText(/No place found|onerro/).first().waitFor();
    assert.equal(await page.locator("#results .place img, #results p img").count(), 0, "a place name must never become HTML");
    await page.locator("#query").fill("zzxqkjhgfdwq"); await page.getByText("No place found").waitFor();
    await page.locator("#query").fill("x".repeat(300)); assert.equal((await page.locator("#query").inputValue()).length, 120);
    await page.locator("#query").fill("Sydney Opera House"); await page.locator("#results .place").first().tap();
    await page.getByText("No road route").waitFor(); await shot("odd-no-road"); await fits(page, "no road");
    await ctx.setOffline(true); await button(page, "Try again").tap(); await page.getByText("Check your internet").waitFor({ timeout: 30000 });
    await ctx.setOffline(false); await button(page, "Close").tap(); await page.locator("#where").waitFor();
    for (let n = 0; n < 3; n++) for (const p of ["Music", "Phone", "Dashboard", "All apps", "Dashboard", "Maps"]) await button(page, p).tap();
    await page.locator("#where").waitFor();
    await page.evaluate(() => localStorage.setItem("shotgun.recents", "{broken")); await page.reload(); await page.locator("#where").tap(); await button(page, "Close search").waitFor();
    await done();
  },
  async "location refused"() {
    const { page, shot, done } = await open({ permissions: [] });
    await page.getByText("Location is off").waitFor(); await shot("odd-no-location"); await fits(page, "no location");
    await pick(page, "Pakuwon Mall"); await page.getByText("no starting point").waitFor();
    await done();
  },
  async "map and kept places: drag, zoom, favourites, a Google link"() {
    const { page, shot, done } = await open();
    await wait(4000); const box = await page.locator("#mapcard").boundingBox(), centre = button(page, "Centre the map on me");
    assert.ok(!await centre.isVisible());
    await page.mouse.move(box.x + 250, box.y + 220); await page.mouse.down(); for (let i = 1; i <= 8; i++) await page.mouse.move(box.x + 250 - i * 18, box.y + 220 - i * 5); await page.mouse.up(); await wait(700);
    assert.equal(await page.evaluate(() => document.body.dataset.page), "dash", "dragging the map stays on the dashboard"); await centre.waitFor(); await shot("map-dragged"); await fits(page, "dragged"); await centre.tap(); await wait(800);
    await page.mouse.click(box.x + 120, box.y + 250); await page.waitForFunction(() => document.body.dataset.page === "drive"); await wait(1200);
    const metres = () => page.evaluate(() => Number(document.querySelector("#map").dataset.zoom)); const z = await metres();
    await button(page, "Zoom in").tap(); await wait(500); assert.ok(await metres() > z + 0.5); await button(page, "Zoom out").tap(); await wait(400); await button(page, "Zoom out").tap(); await wait(500); assert.ok(await metres() < z - 0.5); await shot("map-zoom"); await fits(page, "zoomed");
    await page.locator("#where").tap(); await page.locator("#query").fill("Bakso Jalil"); await page.locator("#results .place").first().waitFor(); assert.match(await page.locator("#results").getByRole("link", { name: /Search Google Maps/ }).getAttribute("href"), /google\.com\/maps\/search\/Bakso%20Jalil\/@-7/);
    await page.getByRole("button", { name: /^Add Bakso Jalil/ }).first().tap(); await page.getByRole("button", { name: /^Remove Bakso Jalil/ }).first().waitFor(); await shot("map-star");
    await page.locator("#query").fill("https://maps.app.goo.gl/abc"); await page.getByText("This link has no place").waitFor();
    await page.locator("#query").fill("https://www.google.com/maps/place/Penyetan+Pak+Nun+kendung/@-7.28,112.63,14z/data=!3m1!8m2!3d-7.2581591!4d112.634605"); await page.locator("#results .place", { hasText: "Penyetan Pak Nun kendung" }).tap();
    await button(page, "Go").waitFor(); await button(page, "Close").tap(); await page.locator("#kept").getByText("Favourites").waitFor(); await page.locator("#kept").getByText("Recents").waitFor(); await wait(600); await shot("map-kept"); await fits(page, "kept places");
    await page.reload(); await wait(1000); await page.locator("#where").tap(); await page.locator("#results").getByText("Favourites").waitFor(); await shot("map-kept-search"); await page.locator("#results .place").first().tap(); await button(page, "Go").waitFor();
    await done();
  },
  async "sidebar and swiping"() {
    const { page, shot, done } = await open();
    await wait(2500); assert.match(await page.locator("#speed b").textContent(), /^(0|--)$/);
    const on = () => page.evaluate(() => document.body.dataset.page), link = (n) => page.locator("#apps").getByRole("link", { name: n, exact: true }), icon = (n) => page.locator("#apps").getByRole("button", { name: n, exact: true });
    const still = () => page.waitForFunction(() => !document.body.classList.contains("turning"));
    for (const dx of [200, -200]) { await swipe(page, dx); assert.equal(await on(), "apps", "both directions open the apps"); await button(page, "Dashboard").tap(); await still(); assert.equal(await on(), "dash"); }
    // Both pages move together under the finger, and let go it runs on from there without a jump back.
    const lefts = () => page.evaluate(() => [document.querySelector("#drive"), [...document.querySelectorAll("#apps")].at(-1)].map((e) => new DOMMatrix(getComputedStyle(e).transform).e));
    const wide = page.viewportSize().width; await page.mouse.move(280, 110); await page.mouse.down(); for (let x = 280; x >= 100; x -= 10) await page.mouse.move(x, 111);
    const [a, b] = await lefts(); assert.ok(a < -150 && a > -185, `the page follows the finger: ${a}`); assert.equal(Math.round(b - a), wide, "the next page is right beside it"); await shot("swipe-half");
    await page.evaluate(() => { window.track = []; const f = () => { track.push(new DOMMatrix(getComputedStyle(document.querySelector("#drive")).transform).e); if (document.body.classList.contains("turning")) requestAnimationFrame(f); }; f(); });
    await page.mouse.up(); await still(); const track = (await page.evaluate(() => window.track)).filter((x, i, all) => i < all.length - 1 || x !== 0);
    assert.ok(track.length > 5 && track.every((x, i) => !i || x <= track[i - 1] + 1), `never backwards: ${track.map(Math.round)}`); assert.equal(await on(), "apps"); await button(page, "Dashboard").tap(); await still();
    assert.equal(await page.locator("#apps").count(), 1, "nothing is left behind");
    await swipe(page, 30); assert.equal(await on(), "dash", "a small move is no swipe");
    await swipe(page, -200); await icon("Spotify").waitFor(); assert.equal(await link("Apple Music").getAttribute("href"), "music://"); await shot("apps-1"); await fits(page, "apps 1");
    await swipe(page, -200); await link("Podcasts").waitFor(); await shot("apps-2"); await fits(page, "apps 2");
    // As many pages as there are apps for: the last one stays, and the way back passes them all.
    const names = () => page.locator("#apps").innerText(), pages = []; for (let now = await names(); now !== pages.at(-1) && pages.length < 9; now = await names()) { pages.push(now); await swipe(page, -200); } assert.ok(pages.length < 9, "the last page stays"); await shot("apps-last"); await fits(page, "last apps");
    for (let i = 0; i < pages.length; i++) await swipe(page, 200); assert.equal(await on(), "apps"); await icon("Spotify").waitFor(); await swipe(page, 200); assert.equal(await on(), "dash");
    const onward = async (name) => { for (let i = 0; i < 9 && !await page.locator("#apps").getByRole("button", { name }).count(); i++) { await page.keyboard.press("ArrowRight"); await still(); } }; await onward("Edit sidebar"); await page.locator("#apps").getByRole("button", { name: "Edit sidebar" }).tap();
    const row = (n) => page.locator("#form").getByRole("button", { name: n, exact: true });
    for (const n of ["Spotify", "Save parking", "Waze", "WhatsApp"]) await row(n).tap(); await shot("sidebar-edit"); await fits(page, "edit sidebar"); await button(page, "Close").tap();
    await button(page, "Dashboard").tap(); const extra = page.locator("#side [data-extra]"); assert.equal(await extra.count(), 4);
    await fits(page, "full sidebar"); await shot("sidebar-full"); await extra.nth(1).tap(); await page.getByText("Parking spot saved").waitFor(); await extra.last().scrollIntoViewIfNeeded(); await wait(300); await shot("sidebar-scrolled");
    await page.setViewportSize({ width: 390, height: 844 }); await wait(700); await shot("sidebar-portrait"); await fits(page, "sidebar portrait"); await swipe(page, -200); await wait(300); await shot("apps-portrait"); await fits(page, "apps portrait");
    await page.reload(); assert.equal(await extra.count(), 4, "kept after a restart");
    // Maps, Music and Phone can go too, and then stand among the apps.
    const edit = async (...names) => { await page.getByRole("button", { name: "Settings", exact: true }).first().waitFor({ state: "attached" }); await page.evaluate(() => document.querySelector("#apps [aria-label=Settings]")?.click()); await page.getByRole("button", { name: /Edit sidebar/ }).tap(); for (const n of names) await row(n).tap(); };
    const apps = async () => { await button(page, "All apps").tap(); await still(); for (let i = 0; i < 9 && !await page.locator("#apps [aria-label=Settings]").count(); i++) await swipe(page, -200); };
    await apps(); await edit("Maps", "Music", "Phone"); await shot("sidebar-choose"); await button(page, "Close").tap();
    assert.equal(await page.locator("#side [data-go]").count(), 0); await shot("sidebar-without"); await page.reload(); assert.equal(await page.locator("#side [data-go]").count(), 0, "gone after a restart");
    await button(page, "All apps").tap(); await still(); await page.locator("#apps").getByRole("button", { name: "Phone" }).tap(); assert.equal(await on(), "calls"); await button(page, "Dashboard").tap();
    await apps(); await edit("Maps", "Music", "Phone"); await button(page, "Close").tap(); assert.equal(await page.locator("#side [data-go]").count(), 3); await button(page, "Dashboard").tap(); await still();
    await allApps(page); await page.locator("#apps").getByRole("button", { name: "Settings" }).tap(); await page.getByRole("button", { name: /Edit sidebar/ }).tap(); await row("Waze").tap(); await button(page, "Close").tap(); assert.equal(await extra.count(), 3);
    await done();
  },
  async "calls and settings"() {
    const { page, shot, done } = await open();
    await button(page, "Phone").tap(); await wait(500); await shot("calls-empty"); await fits(page, "calls");
    await page.getByRole("button", { name: /Add a person/ }).tap(); await button(page, "Save").tap(); await page.getByText("Fill in a name").waitFor();
    await page.getByLabel("Name", { exact: true }).fill("Ibu"); await page.getByLabel("Phone number").fill("+62 812-3456 789"); await button(page, "Save").tap();
    assert.equal(await page.getByRole("link", { name: "Call Ibu" }).getAttribute("href"), "tel:+628123456789"); await shot("calls-person");
    await button(page, "Keypad").tap(); for (const k of ["1", "1", "2"]) await button(page, k).tap(); assert.equal(await page.getByLabel("Number", { exact: true }).inputValue(), "112"); await shot("calls-keypad"); await button(page, "Close").tap();
    await page.getByRole("button", { name: /Hands-free/ }).tap(); await shot("calls-handsfree"); await button(page, "Close").tap();
    await button(page, "Remove a person").tap(); await button(page, "Ibu").tap(); assert.equal(await page.getByRole("link", { name: "Call Ibu" }).count(), 0);
    await allApps(page); await wait(500); await shot("apps"); await fits(page, "all apps"); await button(page, "Settings").tap(); await shot("settings"); await page.getByRole("button", { name: /Driver sits/ }).tap();
    assert.ok((await button(page, "Maps").boundingBox()).x < 100, "dock on the left"); await button(page, "Maps").tap(); await wait(1500); await shot("settings-dock-left"); await fits(page, "dock left"); await fillsScreen(page, "dock left"); await button(page, "Dashboard").tap(); await wait(800); await fits(page, "dashboard, dock left"); await airy(page, "dock left");
    await done();
  },
  async "triprank: a drive, a friend by link, the board, leaving"() {
    const one = await open(), two = await open({ landscape: false }), rank = (p) => p.locator("#rank"), tab = (p, n) => rank(p).locator(".tabs").first().getByRole("button", { name: n, exact: true });
    for (const p of [one.page, two.page]) p.on("dialog", (d) => d.accept());
const tag = Date.now().toString(36), PASS = "kucing hitam makan ikan " + tag, NEW = "sapi biru naik sepeda " + tag, entry = (p) => rank(p).locator("form.entry").first(), account = async (p) => { await button(p, "Account").tap(); await rank(p).locator("summary").first().waitFor(); }, bar = (p) => rank(p).locator(".meter").first();
    const join = async (p, name) => { await p.getByLabel("Username", { exact: true }).fill(name); await p.getByLabel("Email", { exact: true }).fill(`shotgun-test-${name}@example.com`); await p.getByLabel("Password", { exact: true }).fill(PASS); await p.getByLabel("Your car").fill("Mobilio"); await button(p, "Create account").tap(); await rank(p).getByText(`${name} (you)`).waitFor(); };
    const life = "life_" + tag, pal = "pal_" + tag; let secret = PASS;
    try {
      await allApps(one.page); await button(one.page, "TripRank").tap(); await rank(one.page).waitFor(); assert.match(await rank(one.page).innerText(), /Waiting/); await one.shot("rank-drive-idle"); await fits(one.page, "rank drive");
      for (let n = 0; n < 45; n++) { await one.ctx.setGeolocation({ latitude: START.latitude + n * 0.00014, longitude: START.longitude, accuracy: 5 }); await wait(1000); }
      await rank(one.page).getByText("Recording").waitFor(); await one.shot("rank-drive"); await tab(one.page, "Trips").tap(); await one.page.evaluate(() => dispatchEvent(new Event("pagehide"))); await tab(one.page, "Trips").tap(); assert.equal(await rank(one.page).locator(".tile").count(), 1, "the drive is in the list"); await one.shot("rank-trips"); await fits(one.page, "rank trips");
      await tab(one.page, "Radar").tap(); await one.shot("rank-radar"); await fits(one.page, "rank radar"); await tab(one.page, "Ranks").tap(); await one.shot("rank-login"); await fits(one.page, "rank login"); await button(one.page, "Log in").tap(); await rank(one.page).getByText("Type your email address").waitFor();
      await button(one.page, "Forgot password").tap(); await one.page.getByLabel("Email", { exact: true }).fill(`shotgun-nobody-${tag}@example.com`); await button(one.page, "Send the link").tap(); await rank(one.page).getByText("If this email has an account").waitFor(); await button(one.page, "Back to log in").tap(); await button(one.page, "Create an account").tap();
      const user = one.page.getByLabel("Username", { exact: true }), field = one.page.getByLabel("Password", { exact: true }); await user.fill("9x"); await rank(one.page).getByText("At least 3 characters").waitFor(); await user.fill("Admin"); await rank(one.page).getByText("reserved").waitFor(); await user.fill(life); await rank(one.page).getByText(`${life} is free`).waitFor();
      const level = () => bar(one.page).getAttribute("data-level"); assert.equal(await level(), "0"); await field.fill("password123"); assert.equal(await level(), "1"); await one.page.getByLabel("Email", { exact: true }).fill("a@b.co"); await button(one.page, "Create account").tap(); await rank(one.page).getByRole("alert").getByText("Easy to guess").waitFor(); await field.fill("sunflower7x"); assert.ok(["2", "3"].includes(await level())); await one.shot("rank-register"); await field.fill(PASS); assert.equal(await level(), "4");
      assert.equal(await field.getAttribute("type"), "password"); await one.page.getByLabel("Show password").tap(); assert.equal(await field.getAttribute("type"), "text"); assert.equal(await field.getAttribute("autocomplete"), "new-password"); await one.shot("rank-register-strong"); await fits(one.page, "rank register"); await join(one.page, life); await rank(one.page).getByText("Confirm your email").waitFor(); await one.shot("rank-alone"); await fits(one.page, "rank alone");
      assert.ok(!(await one.page.evaluate(() => JSON.stringify(localStorage))).includes(PASS), "the password is saved nowhere");
      await two.page.goto(`http://127.0.0.1:${PORT}/?friend=${life}`); await rank(two.page).waitFor(); assert.ok(!two.page.url().includes("friend=")); await two.page.getByLabel("Username", { exact: true }).fill(life); await rank(two.page).getByText(`${life} is taken`).waitFor(); await two.shot("rank-register-portrait"); await join(two.page, pal); await two.shot("rank-portrait"); await fits(two.page, "rank portrait"); assert.equal(await two.page.getByLabel("Their username").inputValue(), life);
      await button(two.page, "Add friend").tap(); await rank(two.page).getByText("after a yes").waitFor();
      await tab(one.page, "Ranks").tap(); await rank(one.page).getByText("Wants to be your friend").waitFor(); await one.shot("rank-request"); await rank(one.page).getByRole("button", { name: "Accept" }).tap(); await rank(one.page).getByText(pal, { exact: true }).waitFor();
      await wait(400); await one.shot("rank-board"); await fits(one.page, "rank board"); await tab(two.page, "Ranks").tap(); await rank(two.page).getByText(life, { exact: true }).waitFor(); await two.shot("rank-board-portrait");
      await one.ctx.setOffline(true); await tab(one.page, "Ranks").tap(); await rank(one.page).getByText("No connection. Try again").waitFor({ timeout: 20000 }); await one.ctx.setOffline(false); await one.page.reload(); await allApps(one.page); await button(one.page, "TripRank").tap(); await tab(one.page, "Ranks").tap(); await rank(one.page).getByText(pal, { exact: true }).waitFor();
      // The account: another name, another password, out and in again.
      await account(one.page); await one.shot("rank-account"); await fits(one.page, "rank account"); const part = (n) => rank(one.page).locator("details", { hasText: n }).first(), open1 = async (n) => { await part(n).locator("summary").tap(); };
      await open1("Username and car"); await part("Username and car").getByLabel("Username", { exact: true }).fill(life + "2"); await part("Username and car").getByRole("button", { name: "Save" }).tap(); await rank(one.page).locator(".tile").getByText(life + "2").first().waitFor();
      await open1("Change password"); await part("Change password").getByLabel("Current password").fill("wrong password 1"); await part("Change password").getByLabel("New password").fill(NEW); await wait(300); await one.shot("rank-password"); await part("Change password").getByRole("button", { name: "Change password" }).tap(); await part("Change password").getByText("Email or password is wrong").waitFor(); await part("Change password").getByLabel("Current password").fill(PASS); await part("Change password").getByRole("button", { name: "Change password" }).tap(); await one.page.getByText("Password changed").waitFor(); secret = NEW;
      await button(one.page, "Log out").tap(); await one.page.getByLabel("Email", { exact: true }).fill(`shotgun-test-${life}@example.com`); await one.page.getByLabel("Password", { exact: true }).fill(NEW); await one.page.keyboard.press("Enter"); await rank(one.page).getByText(`${life}2 (you)`).waitFor(); await rank(one.page).getByText(pal, { exact: true }).waitFor();
    } finally { for (const [p, word] of [[one.page, secret], [two.page, PASS]]) { const name = await p.evaluate(() => JSON.parse(localStorage.getItem("shotgun.rank") ?? "null")?.name); if (!name) continue; if (!await rank(p).count()) { await allApps(p); await button(p, "TripRank").tap(); } await tab(p, "Ranks").tap(); await account(p); const end = rank(p).locator("details", { hasText: "Delete account" });
      await end.locator("summary").tap(); await end.getByLabel("Current password").fill(word); await end.getByRole("button", { name: "Delete my account" }).tap(); await end.getByRole("alert").getByText("to confirm").waitFor(); await end.getByLabel(/Type .* to confirm/).fill(name); await end.getByRole("button", { name: "Delete my account" }).tap(); await rank(p).getByText("Your account is deleted").waitFor(); } }
    await one.done(); await two.done();
  },
  async "friends on the map: off at first, drive, a shared destination, home, off again"() {
    const { Friends } = await import("../docs/triprank.js"), tag = Date.now().toString(36), PASS = "kucing hitam makan ikan " + tag, seats = [];
    const local = (url, o) => { for (const [host, to] of Object.entries(LOCAL ?? {})) url = url.replace(`https://${host}`, to); return fetch(url, o); };
    for (const n of ["ana", "budi"]) { let v = null; const f = new Friends({ get: () => v, set: (x) => (v = x) }, "device0" + n, local); f.sendCheck = async () => {}; await f.register({ name: `${n}_${tag}`, car: "", email: `shotgun-test-${n}-${tag}@example.com`, password: PASS }, { month: "2027-01", metres: 0, trips: 0, score: 0, points: 0 }); seats.push(f); }
    const [ana, budi] = seats; await ana.invite(budi.me.name); await budi.accept(ana.uid);
    try {
      const door = await open(), one = await open({ saved: { rank: ana.me } }), two = await open({ landscape: false, saved: { rank: budi.me } }), part = (p) => p.locator("#rankpart"), row = (p, f) => p.locator(`[data-uid="${f.uid}"]`), mate = (p) => p.locator(".mate svg"); let said = "", yes = false;
      one.page.on("dialog", (d) => { said = d.message(); return yes ? d.accept() : d.dismiss(); });
      const friends = async (p) => { if (!await p.locator("#form[open]").count()) { await allApps(p); await button(p, "TripRank").tap(); } await p.locator("#rank .tabs").first().getByRole("button", { name: "Friends", exact: true }).tap(); };
      await friends(door.page); await part(door.page).getByText("needs a free account").waitFor(); await door.shot("live-door"); await fits(door.page, "friends without an account"); await door.done();
      for (const p of [one.page, two.page]) { await friends(p); await part(p).locator(".picks").first().waitFor(); }
      await row(one.page, budi).getByText("Not sharing").waitFor(); await one.shot("live-off"); await fits(one.page, "friends off"); await two.shot("live-off-portrait"); await fits(two.page, "friends portrait");
      const sharing = one.page.getByRole("button", { name: /Friends see my car/ }); let north = 0; const go = async (n, step = 12) => { for (let i = 0; i < n; i++) { north += step; await one.ctx.setGeolocation({ latitude: START.latitude + north / 111195, longitude: START.longitude, accuracy: 5 }); await wait(1000); } };
      await go(13); assert.equal(await budi.readCar(ana.uid), null, "nothing goes out before the switch is on"); await sharing.tap(); assert.match(said, /where you park/); assert.match(said, /not saved Home/); assert.equal(await sharing.getAttribute("aria-pressed"), "false", "no is no");
      yes = true; await sharing.tap(); assert.equal(await sharing.getAttribute("aria-pressed"), "true"); await button(one.page, "MPV").tap(); await button(one.page, "Red").tap(); await one.shot("live-on"); await fits(one.page, "friends on"); await go(14);
      const sent = await budi.readCar(ana.uid); assert.deepEqual([sent.drives, sent.shape, sent.colour], [1, "van", "red"]); assert.ok(!("speed" in sent)); await friends(two.page); await row(two.page, ana).getByText("Driving now").waitFor(); await two.shot("live-driving-portrait");
      await row(two.page, ana).getByRole("button", { name: "Show" }).tap(); await wait(1500); assert.equal(await onPage(two.page), "drive"); assert.ok(await mate(two.page).isVisible()); assert.match(await two.page.locator(".mate").textContent(), /ana_/); await two.shot("live-map-portrait"); await carVisible(two.page, "a friend on the map").catch(() => {});
      const spot = await mate(two.page).boundingBox(); await go(14); await wait(11000); assert.notDeepEqual(await mate(two.page).boundingBox(), spot, "the car moves on the map"); assert.ok(await two.page.evaluate(() => document.querySelectorAll(".mate").length) === 1); await two.shot("live-trail-portrait");
      // A destination for both.
      await one.page.locator("#form[open]").getByRole("button", { name: "Close" }).tap(); await button(one.page, "Dashboard").tap(); await wait(700); await pick(one.page, "-7.2752, 112.6420"); await button(one.page, "Go").waitFor(); await friends(one.page); await one.page.getByRole("button", { name: /Take friends along/ }).tap(); await go(12); assert.ok((await budi.readCar(ana.uid)).goal, "the destination went along"); await one.shot("live-along"); await fits(one.page, "friends along");
      await friends(two.page); await row(two.page, ana).getByRole("button", { name: "Drive there too" }).tap(); await button(two.page, "Go").waitFor(); await two.shot("live-together"); assert.ok(!(await two.page.evaluate(() => localStorage.getItem("shotgun.live"))), "joining does not share by itself");
      // Near home the place goes, also the last one.
      await one.page.evaluate((at) => localStorage.setItem("shotgun.home", JSON.stringify({ name: "Home", at })), [START.longitude, START.latitude + north / 111195]); await go(12, 9); assert.ok(!("lat" in await budi.readCar(ana.uid)), "near home no place"); await friends(two.page); await row(two.page, ana).getByText("Driving near home").waitFor(); assert.equal(await mate(two.page).count(), 0);
      await sharing.tap(); await wait(1500); assert.equal(await budi.readCar(ana.uid), null, "off is off"); await friends(two.page); await row(two.page, ana).getByText("Not sharing").waitFor();
      // Off without a connection: it says so, and goes on trying.
      await one.page.evaluate(() => localStorage.removeItem("shotgun.home")); await sharing.tap(); await go(12); assert.ok(await budi.readCar(ana.uid)); const cut = (r) => r.abort(); await one.page.route("https://firestore.googleapis.com/**", cut); await sharing.tap(); await one.page.getByText("when there is a connection").waitFor(); await one.shot("live-cut"); await one.page.unroute("https://firestore.googleapis.com/**", cut);
      await one.page.waitForFunction(() => !localStorage.getItem("shotgun.liveDrop"), null, { timeout: 25000 }); assert.equal(await budi.readCar(ana.uid), null, "gone when the connection is back");
      // Logging out takes the car away too.
      await sharing.tap(); await go(12); assert.ok(await budi.readCar(ana.uid)); await one.page.locator("#rank .tabs").first().getByRole("button", { name: "Ranks", exact: true }).tap(); await button(one.page, "Account").tap(); await button(one.page, "Log out").tap(); await one.page.getByLabel("Email", { exact: true }).waitFor(); assert.equal(await budi.readCar(ana.uid), null, "nothing stays behind after logging out");
      await one.done(); await two.done();
    } finally { for (const f of seats) await f.deleteAccount(PASS).catch((e) => console.log("left behind", f.me?.email, e.message)); }
  },
  async "big turn: the arrow close to a turn"() {
    const { ctx, page, shot, done } = await open(); let road; page.on("response", async (r) => { if (r.url().includes("/route/v1/driving/") && r.ok()) road = dense((await r.json()).routes[0].geometry.coordinates); });
    const near = () => page.evaluate(() => document.body.hasAttribute("data-near")), sign = () => page.locator("#strip").evaluate((e) => e.getBoundingClientRect().height);
    let i = 0; const drive = async (most, stop) => { for (let n = 0; n < most && i < road.length && !await stop(); n++, i++) { await ctx.setGeolocation({ longitude: road[i][0], latitude: road[i][1], accuracy: 5 }); await wait(150); } };
    await pick(page, "-7.2752, 112.6420"); await button(page, "Go").tap(); await page.locator("#turn").waitFor(); await button(page, "Music").tap(); await drive(200, near); assert.ok(await near(), "close to a turn");
    await wait(400); assert.ok(await sign() > 250, "a sign, not a strip"); await shot("drive-big-music"); await button(page, "Phone").tap(); await wait(300); assert.ok(await sign() > 250); await page.setViewportSize({ width: 390, height: 844 }); await wait(600); await shot("drive-big-portrait"); await page.setViewportSize({ width: 844, height: 390 }); await wait(600);
    await button(page, "Dashboard").tap(); await wait(1500); assert.ok(await near()); await shot("drive-big-dash"); assert.ok(await page.evaluate(() => [...document.querySelectorAll("#turn small .ico")].every((e) => e.getBoundingClientRect().width < 30)), "only the turn that comes now is large"); await fits(page, "dashboard close to a turn"); await carVisible(page, "close to a turn"); await button(page, "Music").tap();
    await page.locator("#strip").tap(); await wait(900); assert.equal(await onPage(page), "drive", "a tap opens Maps"); await carVisible(page, "maps close to a turn"); await drive(200, async () => !await near()); assert.ok(!await near(), "small again after the turn"); await done();
  },
  async "music: login, controls, trouble"() {
    await fake("reset");
    const { page, shot, done } = await open({ query: `?spotify=http://127.0.0.1:${FAKE}` });
    await button(page, "Music").tap(); await shot("music-connect"); await fits(page, "connect");
    assert.ok(await button(page, "Log in").isDisabled());
    await page.getByLabel("Client ID").fill("test-client-1");
    await button(page, "Log in").tap();
    await page.locator("#music").getByText("Night Drive to Suramadu").waitFor(); await wait(800); await shot("music-playing"); await fits(page, "music"); await noteClear(page, "music");
    assert.ok(!page.url().includes("code="), "the login code must not stay in the address");
    const music = page.locator("#music"), key = (n) => music.getByRole("button", { name: n, exact: true });
    await key("Pause").tap(); await key("Play").waitFor(); await wait(300); assert.ok((await fake("log")).some((c) => c[1] === "/me/player/pause"));
    await key("Play").tap(); await key("Pause").waitFor();
    await key("Next song").tap(); await music.getByText("A Very Long Song Title").waitFor(); await shot("music-long"); await fits(page, "long title");
    await key("Shuffle").tap(); await page.waitForFunction(() => document.querySelector(".shuffle").getAttribute("aria-pressed") === "true");
    await key("Library").tap(); await key("Play Macet").waitFor(); await wait(300); await shot("music-playlists"); await fits(page, "playlists"); await key("Now Playing").tap(); await key("Library").tap(); await key("Play Macet").tap(); await key("Pause").waitFor(); await wait(400); assert.ok((await fake("log")).some((c) => c[3].context_uri === "spotify:playlist:1"));
    await button(page, "Dashboard").tap(); await wait(800); await shot("music-card"); await fits(page, "card"); await button(page, "Open music").tap(); await key("Shuffle").waitFor(); await button(page, "Dashboard").tap();
    // A swipe on the player changes the song and stays on the dashboard, a small one does nothing.
    const title = () => page.locator("#playing .title").textContent(), sent = async (what) => (await fake("log")).filter((c) => c[1] === "/me/player/" + what).length;
    const drag = async (dx, look, pause = 12) => { const b = await page.locator("#playing").boundingBox(), x = b.x + b.width / 2, y = b.y + 40; await page.mouse.move(x, y); await page.mouse.down(); for (let i = 1; i <= 8; i++) { await page.mouse.move(x + dx * i / 8, y + 1); await wait(pause); } await look?.(); await page.mouse.up(); };
    const first = await title(), nexts = await sent("next"), all = (await fake("log")).length; for (const dx of [18, -18, 26]) { await drag(dx); await wait(500); if (await onPage(page) !== "dash") { await button(page, "Dashboard").tap(); await wait(700); } } assert.equal((await fake("log")).length, all, "a small move is no swipe");
    await drag(-150, async () => { assert.ok(await page.locator("#playing .open").evaluate((e) => new DOMMatrix(getComputedStyle(e).transform).m41) < -100, "the song follows the finger"); await shot("music-swipe"); }, 90);
    await page.waitForFunction((t) => document.querySelector("#playing .title").textContent !== t, first); await wait(700); assert.equal(await sent("next"), nexts + 1, "exactly one song"); assert.equal(await onPage(page), "dash", "neither the music page nor the apps open");
    assert.deepEqual(await page.locator("#playing .open").evaluate((e) => [getComputedStyle(e).transform, getComputedStyle(e).opacity]), ["none", "1"], "it stands in its place again");
    await drag(150); await page.waitForFunction((t) => document.querySelector("#playing .title").textContent === t, first); assert.equal(await sent("previous"), 1); await wait(700);
    await drag(-150); await drag(-150); await wait(2500); assert.equal(await sent("next"), nexts + 3, "two quick ones"); assert.equal(await page.locator("#playing .open").evaluate((e) => getComputedStyle(e).transform), "none"); await shot("music-swiped");
    // Every button shows the press, also a very short one, and comes back.
    for (const name of ["Next song", "Pause", "Previous song", "Open Maps", "Home"]) {
      const b = page.locator(`#page-dash [aria-label="${name}"]:visible, main [aria-label="${name}"]:visible`).first(); if (!await b.count()) continue;
      const box = await b.boundingBox(); await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2); await page.mouse.down(); await wait(160);
      const scale = (e) => new DOMMatrix(getComputedStyle(e.closest(".keys") ? e.querySelector(".ico") : e).transform).a; assert.ok(await b.evaluate(scale) < 0.95, name + " sinks in"); if (name === "Pause") await shot("music-pressed");
      await page.mouse.move(5, 5); await page.mouse.up(); await wait(700); assert.ok(Math.abs(await b.evaluate(scale) - 1) < 0.01, name + " springs back");
    }
    await page.setViewportSize({ width: 390, height: 844 }); await wait(800); await shot("music-card-portrait"); await fits(page, "card portrait"); await button(page, "Music").tap(); await wait(500); await shot("music-portrait"); await fits(page, "music portrait");
    await fake("computer"); await page.getByRole("button", { name: /Move to this phone/ }).tap({ timeout: 12000 }); await page.getByRole("button", { name: /Move to this phone/ }).waitFor({ state: "hidden" });
    await fake("asleep"); await key("Pause").tap(); await music.getByRole("link", { name: "Open Spotify" }).waitFor(); await shot("music-asleep"); await wait(7000); assert.ok(await music.getByRole("link", { name: "Open Spotify" }).isVisible());
    await fake("premium"); await fake("ok"); await key("Play").waitFor({ timeout: 12000 }); await fake("premium"); await key("Next song").tap(); await music.getByText("with Premium").waitFor();
    await fake("busy"); await music.getByText("slow down").waitFor({ timeout: 12000 });
    await fake("ok"); await music.getByText("slow down").waitFor({ state: "hidden", timeout: 12000 });
    // Logging out while a token renewal is on its way must stay logged out.
    await page.evaluate(() => { const real = window.fetch; window.fetch = async (u, o) => { const a = await real(u, o); if (String(u).includes("/api/token")) await new Promise((r) => setTimeout(r, 2500)); return a; }; });
    const saved = await page.evaluate(() => ({ ...localStorage })); await fake("drop"); await wait(6500);
    await allApps(page); await button(page, "Settings").tap(); await button(page, "Log out of Spotify").tap(); await wait(4000);
    assert.equal(await page.evaluate(() => localStorage.getItem("shotgun.spotify.refresh")), null, "logged out");
    await page.evaluate((s) => Object.assign(localStorage, s), saved); await page.evaluate((r) => localStorage.setItem("shotgun.spotify.refresh", JSON.stringify(r)), (await fake("refresh")).refresh);
    await page.reload(); await button(page, "Music").tap(); await key("Library").tap(); await key("Play Macet").waitFor(); await key("Now Playing").tap();
    await fake("expired"); await music.getByText("Log in to Spotify again").waitFor({ timeout: 15000 }); await button(page, "Log in").waitFor(); await shot("music-expired");
    await done();
  },
  async "lyrics: follow, jump, none, offline"() {
    const own = FAKE + 20001, base = `http://127.0.0.1:${own}`; helpers.push(spawn("python3", [root + "e2e/fake_spotify.py", own], { stdio: "ignore" })); await wait(900);
    const { page, shot, done } = await open({ query: `?spotify=${base}` }), mine = (p) => fetch(`${base}/test/${p}`).then((r) => r.json());
    const music = page.locator("#music"), key = (n) => music.getByRole("button", { name: n, exact: true }), now = page.locator(".words .now"), text = () => now.textContent();
    const middle = () => page.evaluate(() => { const b = document.querySelector(".words").getBoundingClientRect(), n = document.querySelector(".words .now").getBoundingClientRect(); return Math.abs(b.top + b.height / 2 - n.top - n.height / 2); });
    await button(page, "Music").tap(); await page.getByLabel("Client ID").fill("test-client-1"); await button(page, "Log in").tap(); await music.getByText("Night Drive to Suramadu").waitFor();
    assert.equal(await key("Lyrics").getAttribute("aria-pressed"), "false"); await key("Lyrics").tap(); await key("Lyrics").tap(); await wait(200); assert.equal(await key("Lyrics").getAttribute("aria-pressed"), "false"); await key("Lyrics").tap(); await now.waitFor(); await wait(900); await shot("music-lyrics"); await fits(page, "lyrics");
    assert.ok(await middle() < 12, "the line being sung is in the middle"); const first = await text(); await page.waitForFunction((t) => document.querySelector(".words .now").textContent !== t, first, { timeout: 9000 });
    await page.locator(".words").evaluate((b) => { b.dispatchEvent(new Event("wheel")); b.scrollTop += 700; }); await wait(1500); assert.ok(await middle() > 200, "a finger may read ahead"); await wait(3800); assert.ok(await middle() < 12, "and back to the song");
    await page.locator(".words button").nth(20).evaluate((b) => b.click()); await wait(1500); assert.match(await text(), /^Line 100 /); assert.deepEqual((await mine("log")).filter((c) => c[1] === "/me/player/seek").at(-1)[2], { position_ms: "100000" });
    await key("Pause").tap(); await wait(900); const held = await text(); await wait(5500); assert.equal(await text(), held, "paused words stand still"); await key("Play").tap();
    await key("Library").tap(); await key("Now Playing").tap(); await now.waitFor(); await page.setViewportSize({ width: 390, height: 844 }); await wait(900); await shot("music-lyrics-portrait"); await fits(page, "lyrics portrait"); await page.setViewportSize({ width: 844, height: 390 });
    await key("Next song").tap(); await music.getByText("No lyrics found for this song").waitFor(); await shot("music-lyrics-none"); await key("Next song").tap(); await music.getByText("Hujan turun lagi").waitFor();
    await mine("lyricsdown"); await key("Next song").tap(); await music.getByText("No connection. Lyrics come").waitFor(); await fits(page, "lyrics offline"); await mine("ok"); await now.waitFor({ timeout: 12000 });
    await key("Lyrics").tap(); await wait(300); assert.ok(!await page.locator(".words").isVisible()); assert.ok(await music.locator(".player > .art").isVisible()); await done();
  },
  async "library: everything of Spotify without its app"() {
    const own = FAKE + 20000, base = `http://127.0.0.1:${own}`; helpers.push(spawn("python3", [root + "e2e/fake_spotify.py", own], { stdio: "ignore" })); await wait(900);
    const ask = async (what) => (await fetch(`${base}/test/${what}`)).json(), log = async (method, path) => (await ask("log")).filter((c) => c[0] === method && c[1] === path), last = async (path) => (await log("PUT", path)).at(-1);
    const { page, shot, done } = await open({ query: `?spotify=${base}` }), music = page.locator("#music"), list = page.locator(".lists");
    const key = (n) => music.getByRole("button", { name: n, exact: true }), tab = (n) => page.locator(".tabs").getByRole("button", { name: n, exact: true }), field = page.getByLabel("Search Spotify", { exact: true });
    const row = (title) => page.locator(".song", { has: page.getByText(title, { exact: true }) }), rows = () => page.locator(".song").count(), hearted = (b) => b.getAttribute("aria-pressed");
    const spotify = page.locator("#apps").getByRole("button", { name: "Spotify", exact: true }), asked = []; page.on("request", (r) => asked.push(r.url().replace(base, "")));
    /** What people hit in here must be large enough, on the screen and not cut off. */
    const tidy = async (where) => { await wait(450); await fits(page, where); assert.deepEqual(await page.evaluate(() => { const box = document.querySelector(".lists").getBoundingClientRect(); return [...document.querySelectorAll(".lists button, .tabs button")].filter((e) => e.checkVisibility()).map((e) => [e, e.getBoundingClientRect()]).filter(([e, r]) => r.width < 44 || r.height < 44 || r.left < box.left - 1 || r.right > box.right + 1).map(([e]) => e.ariaLabel || e.textContent); }), [], where + ": small or cut off"); };
    const pull = async (title, dx, dy = 0, look) => { const b = await row(title).boundingBox(), x = b.x + 40, y = b.y + b.height / 2; await page.mouse.move(x, y); await page.mouse.down(); for (let i = 1; i <= 8; i++) await page.mouse.move(x + dx * i / 8, y + dy * i / 8); await look?.(); await page.mouse.up(); await wait(500); };

    // Not connected yet: the button leads to where Spotify gets connected.
    await allApps(page); await spotify.tap(); await page.getByLabel("Client ID").fill("test-client-1"); assert.equal(await onPage(page), "music"); await button(page, "Log in").tap();
    await music.getByText("Night Drive to Suramadu").waitFor(); assert.ok((await page.evaluate(() => localStorage.getItem("shotgun.spotify.refresh"))));

    // The heart of the song that plays, on both pages.
    const heart = page.locator(".player .heart"), small = page.locator("#playing .heart"); await wait(700); assert.equal(await hearted(heart), "false"); assert.equal(await heart.getAttribute("aria-label"), "Like"); await heart.tap();
    await wait(500); assert.deepEqual((await log("PUT", "/me/library")).map((c) => c[2].uris), ["spotify:track:s0"]); assert.equal(await heart.getAttribute("aria-label"), "Remove from Liked Songs"); await shot("library-heart"); await fits(page, "player with a heart");
    await button(page, "Dashboard").tap(); await wait(800); assert.equal(await hearted(small), "true", "the same on the dashboard"); await fits(page, "card with a heart"); await shot("library-card");
    await small.dblclick(); await wait(900); assert.equal(await hearted(small), "true", "twice is as before"); assert.equal(await page.evaluate(async (u) => (await (await fetch(u)).json()).at(-1)[0], base + "/test/log"), "PUT", "and the server ends the same"); await small.tap(); await wait(500); assert.equal((await log("DELETE", "/me/library")).at(-1)[2].uris, "spotify:track:s0");
    await page.setViewportSize({ width: 390, height: 844 }); await wait(700); await fits(page, "card with a heart, upright"); await shot("library-card-upright");
    const over = () => page.evaluate(() => { const r = (q) => document.querySelector(q).getBoundingClientRect(), h = r("#playing .heart"); return ["#playing .art", "#playing .title", "#playing .sub"].filter((q) => { const o = r(q); return o.left < h.right && o.right > h.left && o.top < h.bottom && o.bottom > h.top; }); });
    assert.deepEqual(await over(), []); await page.setViewportSize({ width: 844, height: 390 }); await wait(500); assert.deepEqual(await over(), []); await page.setViewportSize({ width: 740, height: 330 }); await wait(500); assert.deepEqual(await over(), [], "low screen"); await shot("library-card-low"); await page.setViewportSize({ width: 844, height: 390 });

    // Playlists, and the songs in one. Only the tab on screen is loaded.
    await allApps(page); await spotify.tap(); await key("Play Macet").waitFor(); assert.ok(!page.context().pages()[1], "no other page opens"); assert.ok(!asked.some((u) => /me\/(albums|following|tracks)/.test(u)), "nothing is loaded that nobody sees"); await tidy("playlists"); await shot("library-playlists");
    await key("Macet").dblclick(); await wait(900); await row("Song p0").waitFor(); assert.ok(!await last("/me/player/play"), "the second tap of a double tap plays nothing"); assert.equal(await rows(), 61, "a missing song is left out"); await tidy("a playlist"); await shot("library-playlist");
    assert.equal(await row("My own file").getByRole("button").count(), 1, "a file has no heart and no queue");
    await row("Song p2").getByRole("button", { name: "Song p2, Somebody" }).tap(); await wait(900); assert.deepEqual((await last("/me/player/play"))[3], { context_uri: "spotify:playlist:1", offset: { uri: "spotify:track:p2" } }); assert.ok(await row("Song p2").isVisible(), "it stays on the page"); assert.equal(await row("Song p2").getAttribute("aria-current"), "true");
    await key("Shuffle play").tap(); await wait(900); assert.equal((await last("/me/player/shuffle"))[2].state, "true"); assert.deepEqual((await last("/me/player/play"))[3], { context_uri: "spotify:playlist:1" });
    await key("Back").tap(); await key("Galau Malam Minggu").tap(); await music.getByText("Spotify does not let other apps show these songs. You can still play it.").waitFor(); await tidy("a playlist of Spotify"); await shot("library-secret"); await key("Play").tap(); await wait(900); assert.deepEqual((await last("/me/player/play"))[3], { context_uri: "spotify:playlist:2" });
    // A second playlist while the first one still loads.
    await key("Back").tap(); let slow = 1500; await page.route(/playlists\/3\/items/, async (r) => { await wait(slow); await r.continue().catch(() => {}); }); await key("Road Trip With Everyone 2026").tap(); await wait(100); await key("Back").tap(); await key("Galau Malam Minggu").tap(); await wait(2000); assert.equal(await rows(), 0, "the late songs stay out"); await key("Back").tap();
    await key("Play Macet").tap(); await key("Pause").waitFor(); assert.ok(await page.locator(".player").isVisible(), "back to Now Playing"); await key("Library").tap();

    // Liked songs: more come by themselves, a heart goes to the server.
    await tab("Liked Songs").tap(); await row("Liked Song 0").waitFor(); await wait(400); assert.equal(await rows(), 50); await tidy("liked songs"); await shot("library-liked");
    for (let n = 0; n < 12 && await rows() < 120; n++) { await list.evaluate((e) => e.scrollTo(0, e.scrollHeight)); await wait(400); } assert.equal(await rows(), 120); assert.equal(new Set(await page.locator(".song b").allTextContents()).size, 120, "none twice"); await shot("library-liked-end");
    await list.evaluate((e) => e.scrollTo(0, 0)); const third = row("Liked Song 3").locator(".heart"); assert.equal(await hearted(third), "true"); await third.tap(); await wait(400); assert.equal((await log("DELETE", "/me/library")).at(-1)[2].uris, "spotify:track:l3"); assert.equal(await hearted(third), "false"); assert.ok(await row("Liked Song 3").isVisible()); await third.tap(); await wait(400); assert.equal((await log("PUT", "/me/library")).at(-1)[2].uris, "spotify:track:l3");
    await row("Liked Song 1").locator(".what").tap(); await wait(900); const uris = (await last("/me/player/play"))[3].uris; assert.equal(uris.length, 50); assert.deepEqual([uris[0], uris[49]], ["spotify:track:l1", "spotify:track:l50"]);
    await key("Shuffle play").tap(); await wait(900); assert.equal((await last("/me/player/play"))[3].uris.length, 50);

    // To the right adds to the queue. A nudge, a slanted or a vertical move and the other direction do not.
    const plays = (await log("PUT", "/me/player/play")).length, added = async () => (await log("POST", "/me/player/queue")).map((c) => c[2].uri);
    for (const [dx, dy] of [[25, 0], [45, 0], [30, 80], [0, 90], [-120, 0]]) await pull("Liked Song 0", dx, dy); assert.deepEqual(await added(), []);
    await pull("Liked Song 0", 130, 4, async () => { assert.ok(await row("Liked Song 0").locator("> div").evaluate((e) => new DOMMatrix(getComputedStyle(e).transform).e) > 50, "the row follows the finger"); await shot("library-swipe"); });
    await page.getByText("Added to the queue", { exact: true }).waitFor(); await shot("library-added"); assert.deepEqual(await added(), ["spotify:track:l0"]); assert.ok(["none", "matrix(1, 0, 0, 1, 0, 0)"].includes(await row("Liked Song 0").locator("> div").evaluate((e) => getComputedStyle(e).transform)), "it springs back");
    await row("Liked Song 2").getByRole("button", { name: "Add to queue" }).dblclick(); await wait(1000); assert.deepEqual(await added(), ["spotify:track:l0", "spotify:track:l2"], "a double tap adds it once");
    await page.emulateMedia({ reducedMotion: "reduce" }); await pull("Liked Song 1", 130, 0, async () => assert.equal(await row("Liked Song 1").locator("> div").evaluate((e) => getComputedStyle(e).transform), "none")); await page.emulateMedia({ reducedMotion: "no-preference" }); assert.equal((await added()).length, 3, "without motion it works too"); assert.equal((await log("PUT", "/me/player/play")).length, plays, "a swipe is no tap");

    // The queue, with hearts. Albums and artists.
    await tab("Queue").tap(); await row("Song q0").waitFor(); assert.deepEqual((await page.locator(".song b").allTextContents()).slice(0, 4), ["Liked Song 1", "Liked Song 2", "Liked Song 0", "Song q0"]); await wait(500); assert.equal(await hearted(row("Liked Song 2").locator(".heart")), "true"); assert.equal(await hearted(row("Song q0").locator(".heart")), "false"); await row("Song q0").locator(".heart").tap(); await wait(500); assert.equal((await log("PUT", "/me/library")).at(-1)[2].uris, "spotify:track:q0"); await tidy("queue"); await shot("library-queue");
    await row("Song q0").locator(".what").tap(); await wait(900); assert.deepEqual((await last("/me/player/play"))[3], { uris: ["spotify:track:q0", "spotify:track:q1", "spotify:track:q2"] });
    await tab("Albums").tap(); await key("Saved Album 1").tap(); await row("Song x0").waitFor(); assert.match(await row("Song x0").locator("img").getAttribute("src"), /art\/a1/, "the cover of the album"); await row("Song x4").locator(".what").tap(); await wait(900); assert.deepEqual((await last("/me/player/play"))[3], { context_uri: "spotify:album:a1", offset: { uri: "spotify:track:x4" } }); await key("Back").tap();
    await tab("Artists").tap(); await key("Play Followed Artist 2").waitFor(); await tidy("artists"); await shot("library-artists"); await key("Play Followed Artist 2").tap(); await wait(900); assert.deepEqual((await last("/me/player/play"))[3], { context_uri: "spotify:artist:a2" });
    await button(page, "Dashboard").tap(); await button(page, "Music").tap(); await key("Library").tap(); assert.equal(await tab("Artists").getAttribute("aria-pressed"), "true", "the last tab is kept");

    // Search: the newest words win, special characters arrive as typed.
    await field.fill("a&b #1 + c"); await row("Song f0").waitFor(); assert.ok(asked.some((u) => u.includes("/v1/search") && u.includes("q=a%26b+%231+%2B+c&"))); for (const h of ["Songs", "Playlists", "Albums", "Artists"]) assert.equal(await list.getByRole("heading", { name: h, exact: true }).count(), 1); await tidy("search"); await shot("library-search");
    await row("Song f7").locator(".what").tap(); await wait(900); assert.deepEqual((await last("/me/player/play"))[3].uris, ["f7", "f8", "f9"].map((x) => "spotify:track:" + x));
    await key("Found Playlist").tap(); await row("Song p0").waitFor(); await key("Back").tap(); await row("Song f0").waitFor(); assert.equal(await field.inputValue(), "a&b #1 + c", "back to what was found");
    await page.route(/\/search\?q=slow/, async (r) => { await wait(2000); await r.continue().catch(() => {}); }); await field.fill("slow"); await wait(600); await field.fill("nothing"); await music.getByText("Nothing found").waitFor(); await shot("library-nothing"); await wait(2200); assert.ok(await music.getByText("Nothing found").isVisible(), "the slow old answer stays out"); assert.equal(await rows(), 0);
    await field.fill("x".repeat(400)); await wait(700); assert.ok((await field.inputValue()).length <= 250); await field.fill(""); await key("Play Followed Artist 0").waitFor(); assert.equal(await tab("Artists").getAttribute("aria-pressed"), "true", "an empty field goes back to the tab");
    await field.fill("macet"); await row("Song f0").waitFor(); await tab("Playlists").tap(); assert.equal(await field.inputValue(), ""); await key("Play Macet").waitFor();

    // Upright.
    await page.setViewportSize({ width: 390, height: 844 }); await wait(500); await tidy("playlists upright"); await shot("library-playlists-upright"); await tab("Liked Songs").tap(); await row("Liked Song 0").waitFor(); await tidy("liked songs upright"); await shot("library-liked-upright"); await pull("Liked Song 5", 130); await page.getByText("Added to the queue", { exact: true }).waitFor(); await shot("library-added-upright"); assert.equal((await added()).at(-1), "spotify:track:l5");
    await field.fill("love"); await row("Song f0").waitFor(); await tidy("search upright"); await shot("library-search-upright"); await list.evaluate((e) => e.scrollTo(0, e.scrollHeight)); await wait(300); await shot("library-search-upright-end"); await key("Found Album").tap(); await row("Song x0").waitFor(); await tidy("album upright"); await shot("library-album-upright"); await key("Back").tap();
    await page.evaluate(() => document.querySelectorAll(".heart").length); await key("Now Playing").tap(); await wait(400); await fits(page, "player upright with a heart"); await shot("library-player-upright"); await page.setViewportSize({ width: 844, height: 390 }); await key("Library").tap();

    // No connection, then again.
    await tab("Playlists").tap(); await page.route(/\/me\/player\/queue/, (r) => r.abort()); await tab("Queue").tap(); await list.getByText("No connection to Spotify").waitFor(); await tidy("trouble"); await shot("library-offline"); await page.unroute(/\/me\/player\/queue/); await key("Try again").tap(); await row("Song q0").waitFor();
    // Spotify sleeps: the only case that opens its app.
    await ask("asleep"); await row("Song q0").getByRole("button", { name: "Add to queue" }).tap(); await music.getByRole("link", { name: "Open Spotify" }).waitFor(); await tidy("asleep"); await shot("library-asleep"); await tab("Playlists").tap(); await key("Play Macet").waitFor(); await page.setViewportSize({ width: 390, height: 844 }); await tidy("asleep upright"); await shot("library-asleep-upright"); await page.setViewportSize({ width: 844, height: 390 }); await ask("idle"); await key("Macet").tap(); await row("Song p0").waitFor(); await key("Shuffle play").tap(); await music.getByRole("link", { name: "Open Spotify" }).waitFor({ state: "hidden", timeout: 12000 }); assert.equal((await last("/me/player/play"))[2].device_id, "phone", "an idle Spotify is woken"); assert.equal((await ask("log")).at(-1)[1], "/me/player/shuffle"); await key("Back").tap();

    // Spotify wants a pause: tapping on does not ask it again.
    await ask("busy"); await tab("Queue").tap(); await list.getByText("slow down").waitFor(); const before = asked.length; for (let n = 0; n < 4; n++) await key("Try again").tap(); assert.equal(asked.length, before, "no hammering"); await ask("ok"); await wait(5500); await key("Try again").tap(); await row("Song q0").waitFor();

    // A login from before: said by a refusal, and by the permissions in a new token.
    await ask("oldlogin"); await tab("Albums").tap(); await wait(300); const known = await list.getByText("Saved Album 0").count(); assert.equal(known, 1, "what is here stays");
    await page.reload(); await button(page, "Music").tap(); await key("Library").tap(); await key("Play Macet").waitFor(); for (const n of ["Liked Songs", "Albums", "Artists"]) { await tab(n).tap(); await list.getByText("Log in once more so Shotgun may read your library").waitFor(); assert.equal(await rows(), 0); } await tidy("old login"); await shot("library-old-login");
    await tab("Queue").tap(); await row("Song q0").waitFor(); await field.fill("still"); await row("Song f0").waitFor(); assert.ok(!asked.slice(-12).some((u) => /contains/.test(u)), "likes are not asked for"); await row("Song f0").locator(".heart").tap(); await page.locator("#toast").getByText("Log in once more").waitFor();
    await tab("Albums").tap(); await ask("ok"); await key("Log in").tap(); await music.getByText("Now Playing").or(key("Library")).first().waitFor(); await key("Library").tap(); await tab("Liked Songs").tap(); await row("Liked Song 0").waitFor();
    // The same from a refusal alone, while the token still says yes.
    await ask("oldlogin"); await tab("Artists").tap(); await list.getByText("Log in once more").waitFor(); await ask("ok");

    // Logging out while a list loads.
    await page.reload(); await button(page, "Music").tap(); await key("Library").tap(); await page.route(/\/me\/tracks/, async (r) => { await wait(1500); await r.continue().catch(() => {}); }); await tab("Liked Songs").tap(); await allApps(page); await button(page, "Settings").tap(); await button(page, "Log out of Spotify").tap(); await wait(2000); assert.equal(await page.locator(".song, .list, .heart:visible").count(), 0, "nothing stays");
    await allApps(page); await spotify.tap(); await button(page, "Log in").waitFor();
    await done();
  },
};

function dense(points) {
  const out = [points[0]];
  for (const q of points.slice(1)) { const p = out.at(-1), n = Math.max(1, Math.floor(Math.hypot((q[0] - p[0]) * 110300, (q[1] - p[1]) * 111195) / 20)); for (let k = 1; k <= n; k++) out.push([p[0] + (q[0] - p[0]) * k / n, p[1] + (q[1] - p[1]) * k / n]); }
  return out;
}

const chosen = Object.entries(tests).filter(([n]) => n.includes(only));
const results = await Promise.all(chosen.map(async ([name, run]) => { const t = Date.now(); try { await run(); return [true, `ok    ${name} (${Math.round((Date.now() - t) / 1000)}s)`]; } catch (e) { return [false, `FAIL  ${name}\n      ${e.message.split("\n").slice(0, 14).join("\n      ")}\n      ${(e.stack.match(/e2e\.mjs:\d+/g) ?? []).join(" ")}`]; } }));
results.forEach(([, line]) => console.log(line));
await browser.close();
process.exit(results.every(([ok]) => ok) ? 0 : 1);
