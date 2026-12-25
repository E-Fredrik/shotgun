import assert from "node:assert/strict";
import { test } from "node:test";
import { Glide, Announcer, Roads, Tracker, clock, dialable, distance, duration, googlePlace, icon, instruction, jamsOn, metres, paint, readJams, readWeather, sky, slowness, spoken } from "../docs/nav.js";

const at = (e, n) => [112.63 + e / (111195 * Math.cos(-7.28 * Math.PI / 180)), -7.28 + n / 111195];
const step = (type, modifier, d, name = "", more = {}) => ({ distance: d, name, driving_side: "left", maneuver: { type, modifier, ...more } });
const route = (points, steps) => ({ duration: 100, geometry: { coordinates: points }, legs: [{ steps }] });
const lShape = () => new Tracker(route([at(0, 0), at(0, 500), at(300, 500), at(300, 700)],
  [step("depart", "straight", 500), step("turn", "right", 300, "Jalan A"), step("turn", "left", 200, "Jalan B"), step("arrive", "", 0)]));

test("next turn, distance and the turn after it follow the car", () => {
  const t = lShape();
  let p = t.update(at(4, 100));
  assert.equal(p.step.text, "Turn right onto Jalan A");
  assert.ok(Math.abs(p.toStep - 400) < 2 && Math.abs(p.left - 900) < 2 && p.off < 5);
  assert.equal(p.then, null, "300 m apart is not close");
  p = t.update(at(100, 500));
  assert.equal(p.step.text, "Turn left onto Jalan B");
  assert.equal(p.then.icon, "flag"); assert.equal(p.road, "Jalan A");
  assert.ok(Math.abs(p.heading - 90) < 2);
  assert.equal(t.update(at(300, 699)).step.icon, "flag");
});
test("the road behind the car is gone from the line", () => {
  const t = lShape();
  assert.equal(t.ahead().length, 4, "nothing driven yet");
  t.update(at(3, 100)); assert.ok(Math.abs(t.ahead()[0][1] - at(0, 100)[1]) < 1e-6); assert.equal(t.ahead().length, 4);
  t.update(at(100, 500)); assert.equal(t.ahead().length, 3); assert.deepEqual(t.ahead().slice(1), [at(300, 500), at(300, 700)]);
  assert.deepEqual(t.ahead(450, 550).map((p) => p.map((n) => n.toFixed(6))), [at(0, 450), at(0, 500), at(50, 500)].map((p) => p.map((n) => n.toFixed(6))), "a part of it"); assert.deepEqual(t.ahead(60, 50), []);
  t.update(at(300, 700)); assert.ok(t.ahead().length < 2);
});
test("leaving the road shows, and a road used twice does not jump ahead", () => {
  const t = lShape(); t.update(at(0, 300));
  assert.ok(t.update(at(-120, 300)).off > 100);
  const back = new Tracker(route([at(0, 0), at(0, 2000), at(2, 0)], [step("depart", "straight", 2000), step("continue", "uturn", 2000), step("arrive", "", 0)]));
  back.update(at(0, 100)); assert.ok(back.along < 110);
  for (let n = 200; n <= 2000; n += 100) back.update(at(0, n));
  back.update(at(1.5, 1500)); assert.ok(back.along > 2400);
});
test("road names that only change need no action", () => {
  const t = new Tracker(route([at(0, 0), at(0, 900)], [step("depart", "straight", 300), step("new name", "straight", 300, "X"), step("continue", "straight", 300, "Y"), step("arrive", "", 0)]));
  assert.deepEqual(t.steps.map((s) => s.icon), ["flag"]);
});
test("wording and arrows", () => {
  const cases = [
    [step("on ramp", "left", 1, "Jalan Akses Tol Driyorejo", { }), "Take the ramp on the left onto Jalan Akses Tol Driyorejo", "slight-left"],
    [{ ...step("off ramp", "slight left", 1), destinations: "8: Surabaya, Gresik, Pasuruan, Malang" }, "Take the exit on the left toward Surabaya and Gresik", "slight-left"],
    [step("fork", "slight right", 1), "Keep right", "slight-right"],
    [step("roundabout", "straight", 1, "Jalan C", { exit: 2 }), "At the roundabout take the 2nd exit onto Jalan C", "round-left"],
    [step("roundabout", "straight", 1, "", { exit: 11 }), "At the roundabout take the 11th exit", "round-left"],
    [step("continue", "uturn", 1, "Jalan D"), "Make a U-turn onto Jalan D", "uturn-right"],
    [step("end of road", "right", 1), "Turn right", "turn-right"],
    [step("turn", "sharp left", 1), "Turn sharp left", "turn-left"],
    [step("turn", "straight", 1), "Go straight", "up"],
  ];
  for (const [s, text, i] of cases) { assert.equal(instruction(s), text); assert.equal(icon(s), i); }
});
test("each turn is spoken three times at most", () => {
  const a = new Announcer(), said = [], s = { text: "Turn right" };
  for (let d = 1200; d >= 0; d -= 10) { const p = a.phrase({ index: 0, step: s, toStep: d, then: null }, 13); if (p) said.push(p); }
  assert.deepEqual(said, ["In 1.2 kilometres, Turn right", "In 250 metres, Turn right", "Turn right"]);
});
test("numbers", () => {
  assert.deepEqual([distance(43), distance(960), distance(23400), spoken(1000), duration(20), duration(3600), duration(5400), clock(245)], ["40 m", "1.0 km", "23 km", "1 kilometre", "1 min", "1 h", "1 h 30 min", "4:05"]);
  assert.equal(dialable("+62 812-3456 789"), "+628123456789");
  assert.equal(dialable("*888#"), "*888#");
  assert.equal(dialable("hello"), null);
  assert.equal(dialable("javascript:alert(1)"), null);
});

/** 1 km up a divided road, U-turn, 900 m back down the other side, 10 m away. */
const divided = () => new Tracker(route([at(0, 0), at(0, 1000), at(10, 1000), at(10, 100)], [step("depart", "straight", 1000), step("continue", "uturn", 910), step("arrive", "", 0)]));
test("GPS error never skips a U-turn or ends the trip early", () => {
  for (let seed = 1; seed <= 200; seed++) {
    let s = seed * 7919; const error = (max) => ((s = (s * 16807) % 2147483647) / 2147483647 - 0.5) * 2 * max;
    const t = divided(); let drift = 0;
    for (let n = 0; n <= 940; n += 12) {
      drift = Math.max(-12, Math.min(12, drift + error(4)));
      const p = t.update(at(drift + error(4), n + error(6)));
      assert.ok(p.step.icon.startsWith("uturn") && p.left > 800, `seed ${seed} at ${n} m: ${p.step.text}, ${Math.round(p.left)} m left`);
    }
  }
});
test("after the U-turn it follows the way back to the end", () => {
  const t = divided(); let p;
  for (let n = 0; n <= 1000; n += 12) p = t.update(at(0, n));
  p = t.update(at(10, 1000));
  for (let n = 990; n >= 110; n -= 12) p = t.update(at(10, n));
  assert.ok(p.step.icon === "flag" && p.left < 30, JSON.stringify(p));
});
test("waiting just before a turn does not flip to the next one and back", () => {
  const t = lShape(), a = new Announcer(), said = [];
  for (let n = 0; n <= 492; n += 12) { const x = a.phrase(t.update(at(0, n)), 8); if (x) said.push(x); }
  for (let k = 0; k < 40; k++) { const p = t.update(at(0, k % 2 ? 492 : 498)); assert.equal(p.step.text, "Turn right onto Jalan A"); const x = a.phrase(p, 0); if (x) said.push(x); }
  assert.ok(said.length <= 3, said.join(" / "));
});
test("driving the route backwards is noticed", () => {
  const t = lShape(); t.update(at(0, 400)); let p;
  for (let n = 390; n > 250; n -= 12) p = t.update(at(0, n));
  assert.ok(p.wrongWay);
});
test("GPS lost in a tunnel and found again further on", () => {
  const t = lShape(); t.update(at(0, 100)); const p = t.update(at(200, 500));
  assert.ok(Math.abs(t.along - 700) < 15, String(t.along)); assert.equal(p.step.text, "Turn left onto Jalan B");
});

test("stops on the way are announced, reached once and passed", () => {
  const t = new Tracker({ duration: 100, geometry: { coordinates: [at(0, 0), at(0, 500), at(0, 1000)] }, legs: [
    { steps: [step("depart", "straight", 500), step("arrive", "", 0)] }, { steps: [step("depart", "straight", 500), step("arrive", "", 0)] }] }, ["Bakso Jalil"]);
  let p = t.update(at(0, 100));
  assert.equal(p.step.text, "Arrive at Bakso Jalil"); assert.equal(p.reached, null);
  const reached = []; for (let n = 112; n <= 1000; n += 12) { p = t.update(at(0, n)); if (p.reached) reached.push(p.reached.name); }
  assert.deepEqual(reached, ["Bakso Jalil"]); assert.equal(p.step.text, "Arrive at your destination");
});

test("a copied Google Maps link gives the exact place, other links none", () => {
  const p = googlePlace("Look: https://www.google.co.id/maps/place/Caf%C3%A9+%26+Co/@-7.1,112.1,12z/data=!3m1!3d-7.1!4d112.1!8m2!3d-7.25!4d112.75?entry=ttu");
  assert.deepEqual([p.name, p.at], ["Caf\u00e9 & Co", [112.75, -7.25]]);
  for (const bad of ["warung", "https://maps.app.goo.gl/x", "https://google.com.evil.example/maps/place/X/data=!3d-7.1!4d112.1", "https://www.google.com/maps/place/X/@-7.1,112.1,12z", "https://www.google.com/maps/place/X/data=!3d-97.1!4d112.1"]) assert.equal(googlePlace(bad), null, bad);
});

test("the route takes the colour of its own side of the road", () => {
  const line = Array.from({ length: 101 }, (_, i) => at(0, i * 10)), road = (level, ...points) => ({ level, points });
  assert.deepEqual(paint(line, new Roads()).map((p) => p.level), [0]);
  // Mine: free, then a jam from 300 to 600 m. The other side stands still, and so does a road that crosses and one 40 m away.
  const roads = new Roads([road(0, at(-4, 0), at(-4, 300)), road(2, at(-4, 300), at(-4, 600)), road(0, at(-4, 600), at(-4, 1000)), road(3, at(4, 1000), at(4, 0)), road(3, at(-300, 100), at(300, 100)), road(3, at(40, 0), at(40, 1000))]);
  const parts = paint(line, roads), long = (l) => l.slice(1).reduce((n, p, i) => n + metres(l[i], p), 0);
  assert.deepEqual(parts.map((p) => p.level), [0, 2, 0]); assert.ok(Math.abs(long(parts[1].line) - 300) < 20);
  assert.ok(Math.abs(parts.reduce((n, p) => n + long(p.line), 0) - 1000) < 1); parts.slice(1).forEach((p, i) => assert.deepEqual(p.line[0], parts[i].line.at(-1)));
  // While the car drives the end of the jam stays in its place.
  for (const from of [3, 111, 304, 455]) { const rest = paint([at(0, from), ...line.filter((_, i) => i * 10 > from)], roads); assert.ok(metres(rest.at(-1).line[0], parts[2].line[0]) < 0.5, `from ${from}`); }
  // One long straight piece is cut the same way.
  assert.deepEqual(paint([at(0, 0), at(0, 1000)], roads).map((p) => [p.level, Math.round(long(p.line) / 20)]), parts.map((p) => [p.level, Math.round(long(p.line) / 20)]));
  assert.deepEqual([[0.9], [0.6], [0.3], [0.1], [undefined, true]].map((x) => slowness(...x)), [0, 1, 2, 3, 4]);
});
test("a short gap in the data does not cut a jam into pieces, a long one does", () => {
  const cut = (gap) => paint([at(0, 0), at(0, 1000)], new Roads([{ level: 1, points: [at(0, 0), at(0, 300)] }, { level: 1, points: [at(0, 300 + gap), at(0, 1000)] }])).length;
  assert.equal(cut(50), 1); assert.equal(cut(200), 3);
});
test("reported jams: only those on the way count, and closed is worst", () => {
  const item = (category, size, delay, ...points) => ({ geometry: { type: "LineString", coordinates: points }, properties: { iconCategory: category, magnitudeOfDelay: size, delay } });
  const jams = readJams({ incidents: [item(6, 3, 240, at(0, 200), at(0, 300)), item(6, 2, 900, at(6, 300), at(6, 200)), item(8, 4, null, at(0, 600), at(0, 700)), item(6, 0, 5, at(0, 1), at(0, 2)), { geometry: { type: "Point", coordinates: at(0, 0) }, properties: { iconCategory: 6, magnitudeOfDelay: 3 } }, {}] });
  assert.deepEqual(jams.map((j) => [j.level, j.delay]), [[3, 240], [2, 900], [4, 0]]); assert.deepEqual(readJams(null), []);
  const line = [at(0, 0), at(0, 1000)]; assert.deepEqual(jamsOn(line, jams).map((j) => j.level), [3, 4], "not the other side"); assert.deepEqual(jamsOn([at(0, 400), at(0, 1000)], jams).map((j) => j.level), [4], "not what is behind");
  assert.deepEqual(paint(line, new Roads(), new Roads(jams)).map((p) => p.level), [0, 3, 0, 4, 0]);
});

test("weather: now and the worst of the coming hour", () => {
  // 14:20: the coming hour is 14:20 to 15:20, so the values of 15:00 and 16:00 count. 14:00 is over, 17:00 too late.
  const hour = 1798167600, now = hour + 1200;
  const reply = { current: { temperature_2m: 30.5, weather_code: 2, is_day: 1 }, hourly: { time: [0, 1, 2, 3].map((n) => hour + 3600 * n), temperature_2m: [30, 29.2, 27, 20], weather_code: [99, 3, 95, 99], is_day: [1, 1, 0, 0], precipitation_probability: [100, 40, 80, 100] } };
  assert.deepEqual(readWeather(reply, now), { now: { degrees: 31, code: 2, day: true }, next: { degrees: 29, code: 95, day: true }, rain: 80 });
  assert.equal(readWeather({ ...reply, hourly: { ...reply.hourly, precipitation_probability: [null, null, null, null] } }, now).rain, null);
  assert.equal(readWeather(reply, hour + 86400), null, "too old");
  for (const bad of [null, {}, { error: true }, { current: reply.current }, { ...reply, current: null }, { ...reply, hourly: { ...reply.hourly, temperature_2m: [] } }, { ...reply, current: { ...reply.current, temperature_2m: "<b>" } }]) assert.equal(readWeather(bad, now), null);
  assert.deepEqual([0, 2, 3, 45, 51, 61, 65, 71, 80, 82, 95].map((code) => sky({ code, day: true })[1]), ["sun", "sunny", "cloud", "fog", "drizzle", "rain", "heavy", "snow", "rain", "heavy", "storm"]);
  assert.deepEqual([0, 2].map((code) => sky({ code, day: false })[1]), ["moon", "moony"]);
});

test("the car glides: steady between positions, no hop when they are wrong or late", () => {
  const point = (d) => at(0, d), route = { length: 5000, pointAt: point, heading: () => 0 };
  /** Drives with 60 pictures a second. Gives the steps of the car in metres, forward positive. */
  const drive = (fixes, seconds, more = {}) => {
    const g = new Glide(), steps = []; let next = 0, before = null;
    for (let f = 0; f <= seconds * 60; f++) {
      const now = 100 + f / 60;
      while (next < fixes.length && fixes[next][0] <= f / 60) { const [, along, speed = null] = fixes[next++]; g.fix({ at: point(along), tracker: route, along, speed, course: 0, ...more }, now); }
      g.frame(now); const d = Math.sign(g.at[1] - point(0)[1]) * metres(point(0), g.at);
      if (before != null) steps.push(d - before); before = d;
    }
    return { steps, end: before, g };
  };
  // 14 m/s, every position up to 4 m wrong and up to 0.25 s late.
  const noise = [0, 3, -4, 2, 4, -3, 1, -2, 3, 0, -4, 4], fixes = (speed) => noise.map((e, i) => [i + (i % 3) * 0.12, 14 * (i + (i % 3) * 0.12) + e, speed]);
  for (const more of [{}, { tracker: null }]) for (const speed of [14, null]) {
    const { steps } = drive(fixes(speed), 11.5, more), late = steps.slice(120), usual = 14 / 60;
    assert.ok(Math.min(...late) > (speed && !("tracker" in more) ? 0 : -0.06), `never still or backwards: ${Math.min(...late)}`); assert.ok(Math.max(...late) < usual * 2.5, `no hop: ${Math.max(...late)}`);
  }
  // It stops where the car stands, and rests.
  const stop = drive([[0, 0, 14], [1, 14, 14], [2, 26, 6], [3, 28, 0], [4, 28, 0]], 9); assert.ok(Math.abs(stop.end - 28) < 0.5, `${stop.end}`); assert.ok(stop.g.resting); assert.ok(Math.min(...stop.steps) > -0.05);
  // A tunnel: it drives on for a moment, then waits.
  const lost = drive([[0, 0, 14], [1, 14, 14], [2, 28, 14]], 10); assert.ok(lost.end > 28 && lost.end < 28 + 14 * 1.5 + 1, `${lost.end}`); assert.ok(lost.g.resting);
  // Another route starts from where the car is drawn, a far position is taken at once.
  const g = new Glide(); g.fix({ at: at(20, 0), course: 90, speed: 0 }, 0); for (let t = 0; t < 1; t += 1 / 60) g.frame(t); g.fix({ at: at(0, 0), tracker: route, along: 0, speed: 0, course: 0 }, 1); g.frame(1.016); assert.ok(metres(g.at, at(20, 0)) < 2); for (let t = 1.03; t < 6; t += 1 / 60) g.frame(t); assert.ok(metres(g.at, at(0, 0)) < 0.5);
  g.fix({ at: at(0, 4000), tracker: route, along: 4000, speed: 0, course: 0 }, 6); g.frame(6.016); assert.ok(metres(g.at, at(0, 4000)) < 1);
  // It turns the short way: from 350 to 10 degrees over north.
  const c = new Glide(); c.fix({ at: at(0, 0), course: 350, speed: 0 }, 0); c.frame(0); c.fix({ at: at(0, 0), course: 10, speed: 0 }, 1); for (let t = 1; t < 3; t += 1 / 60) { c.frame(t); assert.ok(c.course >= 349 || c.course <= 11, `${c.course}`); } assert.ok(Math.abs(c.course - 10) < 1);
});
