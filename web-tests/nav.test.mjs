import assert from "node:assert/strict";
import { test } from "node:test";
import { Announcer, Tracker, clock, dialable, distance, duration, icon, instruction, spoken } from "../docs/nav.js";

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
  assert.equal(p.then.icon, "flag");
  assert.ok(Math.abs(p.heading - 90) < 2);
  assert.equal(t.update(at(300, 699)).step.icon, "flag");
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
