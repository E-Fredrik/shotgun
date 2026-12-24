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
    if (file === "index.html" && url.searchParams.has("spotify")) data = data.toString().replaceAll("https://api.spotify.com", `https://api.spotify.com http://127.0.0.1:${FAKE}`).replace("img-src", `img-src http://127.0.0.1:${FAKE}`);
    a.writeHead(200, { "Content-Type": TYPES[file.split(".").pop()] ?? "text/plain" }).end(data);
  } catch { a.writeHead(404).end(); }
}).listen(PORT, "127.0.0.1");
await new Promise((r) => setTimeout(r, 900));
const browser = await webkit.launch();
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const fake = (p) => fetch(`http://127.0.0.1:${FAKE}/test/${p}`).then((r) => r.json());

async function open({ landscape = true, query = "", permissions = ["geolocation"] } = {}) {
  const size = landscape ? { width: 844, height: 390 } : { width: 390, height: 844 };
  const ctx = await browser.newContext({ viewport: size, deviceScaleFactor: 2, isMobile: true, hasTouch: true, geolocation: START, permissions, timezoneId: "Asia/Jakarta" });
  const page = await ctx.newPage(), errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  page.on("console", (m) => m.type() === "error" && !/Failed to load resource|WebGL|status of 4|AJAXError/.test(m.text()) && errors.push(m.text()));
  page.setDefaultTimeout(20000);
  // The room an iPhone 13 keeps free for the notch and the home bar. Playwright's WebKit reports none.
  await page.addInitScript(() => document.addEventListener("DOMContentLoaded", () => document.head.append(Object.assign(document.createElement("style"), { textContent: "@media (orientation:landscape){:root{--l:47px;--r:47px;--b:21px}} @media (orientation:portrait){:root{--t:47px;--b:34px}}" }))));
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
  const bad = await page.evaluate(() => [...document.querySelectorAll("button,a,input,h2,b,small")].filter((e) => e.checkVisibility({ visibilityProperty: true }) && !e.closest("#credit,.lists,#near,.scroll,#results,[data-extra]") && !(document.querySelector("dialog[open]") && !e.closest("dialog")))
    .map((e) => [e, e.getBoundingClientRect()]).filter(([e, r]) => r.width && (r.left < -1 || r.top < -1 || r.right > innerWidth + 1 || r.bottom > innerHeight + 1 || (/^(BUTTON|A)$/.test(e.tagName) && (r.height < 44 || r.width < 44))))
    .map(([e, r]) => `${e.tagName} ${e.ariaLabel || e.textContent.slice(0, 30)} ${[r.left, r.top, r.right, r.bottom].map(Math.round)}`));
  assert.deepEqual(bad, [], where);
  // Every button must really be the thing under the finger, near its edges too.
  const covered = await page.evaluate(() => [...document.querySelectorAll("button,a")].filter((e) => e.checkVisibility({ visibilityProperty: true }) && !e.disabled && !e.closest("[inert],#credit,.lists,#near,.scroll,#results,[data-extra]") && !(document.querySelector("dialog[open]") && !e.closest("dialog"))).filter((e) => {
    const r = e.getBoundingClientRect(); return [[.5, .5], [.5, .1], [.5, .9], [.15, .5], [.85, .5]].some(([x, y]) => !e.contains(document.elementFromPoint(r.left + r.width * x, r.top + r.height * y)));
  }).map((e) => e.ariaLabel || e.textContent));
  assert.deepEqual(covered, [], where + ": covered buttons");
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
async function swipe(page, dx) { const { width, height } = page.viewportSize(), x = dx > 0 ? width * 0.1 : width * (width > height ? 0.33 : 0.9), y = height * (width > height ? 0.3 : 0.13); await page.mouse.move(x, y); await page.mouse.down(); for (let i = 1; i <= 8; i++) await page.mouse.move(x + dx * i / 8, y + i); await page.mouse.up(); await wait(450); }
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

const tests = {
  async "drive: search, go, follow, reroute, arrive"() {
    const { ctx, page, shot, done } = await open();
    await wait(4000); await shot("dash-idle"); await fits(page, "dashboard"); await airy(page, "dashboard");
    await button(page, "Open Maps").tap(); await wait(1200); await shot("drive-idle"); await fits(page, "maps"); await fillsScreen(page, "maps"); await airy(page, "maps"); assert.ok(!await page.locator("#playing").isVisible());
    await button(page, "Dashboard").tap(); await page.locator("#playing").waitFor(); await button(page, "Maps").tap(); await fillsScreen(page, "maps from the dock"); await button(page, "Dashboard").tap();
    await pick(page, "Bakso Jalil"); await button(page, "Go").waitFor(); assert.match(await page.locator("#sheet").innerText(), /Bakso Jalil[\s\S]*Taman Apsari/);
    await button(page, "Go").waitFor(); await wait(2500); await shot("drive-preview"); await fits(page, "preview");
    await button(page, "Close").tap();
    // Drive exactly the road the app was given.
    let road; page.on("response", async (r) => { if (r.url().includes("/route/v1/driving/") && r.ok()) road = dense((await r.json()).routes[0].geometry.coordinates); });
    await pick(page, "-7.2752, 112.6420");
    await button(page, "Go").tap();
    const turn = page.locator("#turn");
    await turn.waitFor(); await wait(2500); await shot("drive-turn"); await fits(page, "driving"); await fillsScreen(page, "driving"); await carVisible(page, "start");
    await options(page); await wait(1300); await shot("drive-options"); await fits(page, "options"); await noteClear(page, "maps with options open"); await carVisible(page, "options open"); await options(page);
    const half = Math.floor(road.length / 2), seen = new Set();
    for (let i = 0; i < half; i += 2) { await ctx.setGeolocation({ longitude: road[i][0], latitude: road[i][1], accuracy: 5 }); await wait(120); seen.add(await turn.locator("span").first().textContent()); }
    assert.ok(seen.size >= 2, "instructions should change: " + [...seen]);
    await wait(1200); await shot("drive-moving"); assert.ok(Number(await page.locator("#speed b").textContent()) > 5, "the speed shows"); await carVisible(page, "moving"); assert.ok(await page.locator(".maplibregl-map").count());
    await button(page, "Music").tap(); await page.locator("#strip").waitFor(); await wait(500); await shot("drive-strip"); await fits(page, "music while driving"); await page.locator("#strip").tap();
    await button(page, "Dashboard").tap(); await wait(1500); await shot("dash-driving"); await fits(page, "dashboard driving"); await noteClear(page, "dashboard"); await carVisible(page, "dashboard"); await button(page, "Open Maps").tap();
    const first = road, off = [road[half][0] - 0.0027, road[half][1] - 0.0027];
    for (let k = 0; k < 5; k++) { await ctx.setGeolocation({ longitude: off[0], latitude: off[1] + k * 2e-5, accuracy: 5 }); await wait(250); }
    for (let n = 0; n < 60 && road === first; n++) await wait(250);
    assert.notEqual(road, first, "a new route after leaving the road"); await wait(1500); await shot("drive-rerouted"); await carVisible(page, "rerouted");
    for (const p of road) { await ctx.setGeolocation({ longitude: p[0], latitude: p[1], accuracy: 5 }); await wait(60); if (await page.getByText("You have arrived").isVisible()) break; }
    await page.getByText("You have arrived").waitFor(); await wait(800); await shot("drive-arrived"); await fits(page, "arrived");
    await button(page, "Done").tap(); await page.locator("#where").waitFor();
    await allApps(page); await page.getByRole("link", { name: "Find my car" }).waitFor(); await wait(500); await shot("drive-apps"); await fits(page, "apps");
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
    const link = await page.locator("#sheet").getByRole("link", { name: "Google Maps" }).getAttribute("href");
    assert.match(link, /^https:\/\/www\.google\.com\/maps\/dir\/\?api=1&destination=-7\.\d+%2C112\.\d+&travelmode=driving&dir_action=navigate$/);
    await button(page, "Go").tap(); await page.locator("#turn").waitFor(); await wait(2000); await shot("place-portrait-driving"); await fits(page, "portrait driving"); await noteClear(page, "portrait driving"); await carVisible(page, "portrait");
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
    assert.match(await page.locator("#sheet").getByRole("link", { name: "Google Maps" }).getAttribute("href"), /waypoints=-7\.2829%2C112\.6505/);
    await button(page, "Go").tap(); await page.locator("#turn").waitFor(); await wait(1200); await shot("stops-driving"); await fits(page, "stop driving"); await carVisible(page, "with stops");
    await options(page); await button(page, "Add stop").tap(); await page.locator("#near").getByRole("button", { name: "Fuel" }).tap(); const fuel = await page.locator("#results .place .one").first().textContent(); await page.locator("#results .place").first().tap();
    await button(page, `Remove ${fuel}`).waitFor(); await page.waitForFunction(() => !document.querySelector("#turn b").textContent.includes("New route")); await wait(500); await shot("stops-two"); await fits(page, "two stops");
    await button(page, `Remove ${fuel}`).tap(); await button(page, `Remove ${fuel}`).waitFor({ state: "detached" });
    const before = road; for (let n = 0; n < 40 && road === before; n++) await wait(200); await wait(800);
    for (const p of road) { await ctx.setGeolocation({ longitude: p[0], latitude: p[1], accuracy: 5 }); await wait(35); if (!await button(page, "Remove -7.2829, 112.6505").count()) break; }
    assert.equal(await button(page, "Remove -7.2829, 112.6505").count(), 0, "the stop is behind us"); assert.ok(await page.locator("#turn").isVisible(), "and the trip goes on");
    await done();
  },
  async "traffic: key, wrong key, without key"() {
    const { page, shot, done } = await open();
    await page.route("https://api.tomtom.com/**", (r) => r.fulfill(r.request().url().includes("good") ? { status: 200, contentType: "image/png", headers: { "Access-Control-Allow-Origin": "*" }, body: Buffer.from("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==", "base64") } : { status: 403, headers: { "Access-Control-Allow-Origin": "*" }, body: "" }));
    await wait(2500); await button(page, "Open Maps").tap(); await button(page, "Traffic").tap(); await shot("traffic-setup"); await fits(page, "traffic");
    assert.match(await page.getByRole("link", { name: /Open traffic/ }).getAttribute("href"), /layer=traffic/);
    await button(page, "Save").tap(); await page.getByText("does not look like").waitFor();
    const asked = page.waitForRequest(/tile\/flow\/relative\/\d+\/\d+\/\d+\.png\?key=good/);
    await page.getByLabel("TomTom key").fill("good-key-0123456789"); await button(page, "Save").tap(); await asked;
    assert.equal(await button(page, "Traffic").getAttribute("aria-pressed"), "true"); await button(page, "Traffic").tap(); assert.equal(await button(page, "Traffic").getAttribute("aria-pressed"), "false");
    await page.evaluate(() => localStorage.setItem("shotgun.tomtom", '"bad-key-0123456789"')); await button(page, "Traffic").tap(); await page.getByText("did not accept that key").waitFor(); assert.equal(await page.evaluate(() => localStorage.getItem("shotgun.tomtom")), null);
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
    const on = () => page.evaluate(() => document.body.dataset.page), link = (n) => page.locator("#apps").getByRole("link", { name: n, exact: true });
    for (const dx of [200, -200]) { await swipe(page, dx); assert.equal(await on(), "apps", "both directions open the apps"); await button(page, "Dashboard").tap(); }
    await swipe(page, 30); assert.equal(await on(), "dash", "a small move is no swipe");
    await swipe(page, -200); await link("Spotify").waitFor(); assert.equal(await link("Apple Music").getAttribute("href"), "music://"); await shot("apps-1"); await fits(page, "apps 1");
    await swipe(page, -200); await link("Podcasts").waitFor(); await shot("apps-2"); await fits(page, "apps 2");
    await swipe(page, -200); assert.ok(await link("Podcasts").isVisible(), "the last page stays"); await swipe(page, 200); await link("Spotify").waitFor(); await swipe(page, 200); assert.equal(await on(), "dash");
    await page.keyboard.press("ArrowRight"); await page.keyboard.press("ArrowRight"); await page.locator("#apps").getByRole("button", { name: "Edit sidebar" }).tap();
    const row = (n) => page.locator("#form").getByRole("button", { name: n, exact: true });
    for (const n of ["Spotify", "Save parking", "Waze", "WhatsApp"]) await row(n).tap(); await shot("sidebar-edit"); await fits(page, "edit sidebar"); await button(page, "Close").tap();
    await button(page, "Dashboard").tap(); const extra = page.locator("#side [data-extra]"); assert.equal(await extra.count(), 4);
    await fits(page, "full sidebar"); await shot("sidebar-full"); await extra.nth(1).tap(); await page.getByText("Parking spot saved").waitFor(); await extra.last().scrollIntoViewIfNeeded(); await wait(300); await shot("sidebar-scrolled");
    await page.setViewportSize({ width: 390, height: 844 }); await wait(700); await shot("sidebar-portrait"); await fits(page, "sidebar portrait"); await swipe(page, -200); await wait(300); await shot("apps-portrait"); await fits(page, "apps portrait");
    await page.reload(); assert.equal(await extra.count(), 4, "kept after a restart");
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
    await key("Playlists").tap(); await key("Play Macet").waitFor(); await wait(300); await shot("music-playlists"); await fits(page, "playlists"); await key("Now Playing").tap(); await key("Playlists").tap(); await key("Play Macet").tap(); await key("Pause").waitFor(); await wait(400); assert.ok((await fake("log")).some((c) => c[3].context_uri === "spotify:playlist:1"));
    await button(page, "Dashboard").tap(); await wait(800); await shot("music-card"); await fits(page, "card"); await button(page, "Open music").tap(); await key("Shuffle").waitFor(); await button(page, "Dashboard").tap();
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
    await page.reload(); await button(page, "Music").tap(); await key("Playlists").tap(); await key("Play Macet").waitFor(); await key("Now Playing").tap();
    await fake("expired"); await music.getByText("Log in to Spotify again").waitFor({ timeout: 15000 }); await button(page, "Log in").waitFor(); await shot("music-expired");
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
