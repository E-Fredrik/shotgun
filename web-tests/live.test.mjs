import assert from "node:assert/strict";
import { test } from "node:test";
import { Beacon, Pack, between, isLive, onMap, pause, readCar, status } from "../docs/live.js";

const at = (north) => [112.63, -7.28 + north / 111195], look = { shape: "van", colour: "red" }, T = 1.8e12;
function drive(speeds, { home, goal } = {}) {
  const b = new Beacon(), out = []; let north = 0;
  speeds.forEach((speed, n) => { north += speed; const d = b.next({ at: at(north), accuracy: 5, speed, when: T + n * 1000 }, 361, home, look, goal); if (d) out.push({ n, ...d }); });
  return out;
}
const flat = (v, n) => Array(n).fill(v);

test("nothing goes out before the first drive, then every ten seconds", () => {
  assert.deepEqual(drive(flat(0, 600)), []); assert.deepEqual(drive(flat(1.4, 600)), [], "walking is no drive");
  const d = drive([...flat(0, 50), ...flat(12, 100)]); assert.equal(d[0].n, 50); assert.ok(d.length >= 9 && d.length <= 11, String(d.length)); assert.deepEqual([d[0].drives, d[0].shape, d[0].colour, d[0].course], [1, "van", "red", 1]);
  for (const x of d) for (const k of ["lat", "lon", "at", "course"]) assert.ok(Number.isInteger(x[k]), k); assert.ok(!("speed" in d[0]), "the speed stays here");
});
test("a red light is quiet, parking is told once and then nothing", () => {
  const d = drive([...flat(12, 60), ...flat(0, 2000)]), last = d.at(-1); assert.equal(d.filter((x) => x.n > 60 && x.drives).length, 4, "once a minute");
  assert.equal(last.drives, 0); assert.equal(last.at, Math.round(T / 1000) + 59, "since the car stood"); assert.equal(d.filter((x) => !x.drives).length, 1); assert.ok(last.n < 365);
});
test("near home no place is sent, whether driving or parked", () => {
  const d = drive([...flat(10, 60), ...flat(0, 400)], { home: at(600) }); assert.ok("lat" in d[0]); assert.ok(!("lat" in d.at(-1)) && !("lon" in d.at(-1)) && !("course" in d.at(-1)));
  assert.equal(status(readCar(d.at(-1)), d.at(-1).at + 120), "Parked 2 min ago"); assert.equal(status({ ...readCar(d.at(-1)), drives: true }, d.at(-1).at), "Driving near home"); assert.equal(onMap(readCar(d.at(-1)), d.at(-1).at), false);
});
test("the destination goes along only when asked, and ends with the drive", () => {
  const goal = { name: "x".repeat(99), at: at(50000) }, d = drive([...flat(12, 30), ...flat(0, 320)], { goal }); assert.equal(d[0].goal.length, 60); assert.ok(Number.isInteger(d[0].goalLat)); assert.ok(!("goal" in d.at(-1))); assert.ok(!("goal" in drive(flat(12, 9))[0]));
  const b = new Beacon(), go = (n, g) => b.next({ at: at(0), accuracy: 5, speed: 3, when: T + n * 1000 }, 0, null, look, g); go(0); assert.equal(go(5, goal), null); assert.ok(go(11, goal)?.goal, "a new destination does not wait for the next metres"); assert.equal(new Beacon().next({ at: at(0), accuracy: 500, speed: 20, when: T }, 0, null, look), null);
});
test("records of friends: age, nonsense, the map", () => {
  const car = readCar({ at: 1000, drives: 1, shape: "tank", colour: "constructor", lat: -728000, lon: 11263000, course: 90 }); assert.deepEqual([car.shape, car.colour, car.at], ["hatch", "blue", [112.63, -7.28]]);
  assert.equal(status(car, 1010), "Driving now"); assert.equal(status(car, 1000 + 600), "Last seen 10 min ago"); assert.equal(status({ ...car, drives: false }, 1000 + 7200), "Parked 2 h ago"); assert.equal(status({ ...car, drives: false }, 1000 + 200000), "Parked 2 d ago"); assert.equal(status(null, 5), "Not sharing");
  assert.ok(onMap(car, 1100)); assert.ok(!onMap(car, 1000 + 50000)); assert.ok(!isLive(car, 1200)); for (const bad of [null, {}, { at: "x" }]) assert.equal(readCar(bad), null); assert.equal(readCar({ at: 1, lat: 99e6, lon: 1 }).at, null); assert.equal(status(car, 990), "Driving now", "another clock");
});
test("who falls behind or stops is told once, strangers to the trip never", () => {
  const p = new Pack(), goal = at(50000), now = 5000, c = (north, more = {}) => [{ uid: "b", name: "budi_s", car: { at: at(north), when: now, drives: true, goal: { at: goal }, ...more } }];
  assert.equal(p.hint(at(9000), goal, c(0), now), null, "started elsewhere"); assert.equal(p.hint(at(9000), goal, c(8500), now), null); assert.equal(p.hint(at(12000), goal, c(8800), now), "budi s is 3 kilometres behind"); assert.equal(p.hint(at(13000), goal, c(9000), now), null);
  p.hint(at(13000), goal, c(12900), now); assert.equal(p.hint(at(16000), goal, c(13000), now), "budi s is 3 kilometres behind", "again after catching up");
  assert.equal(p.hint(at(16000), goal, c(13000, { drives: false, goal: null }), now), "budi s has stopped"); assert.equal(p.hint(at(16000), goal, c(13000, { drives: false, goal: null }), now), null);
  assert.equal(new Pack().hint(at(16000), goal, c(13000, { drives: false, goal: null }), now), null); assert.equal(p.hint(at(16000), goal, c(49900, { drives: false, goal: null }), now), null, "arrived"); assert.equal(new Pack().hint(at(0), goal, c(0, { goal: { at: at(0) } }), now), null, "another destination"); assert.equal(p.hint(at(1), null, c(0), now), null);
});
test("looks often only while somebody drives and the free plan allows it", () => {
  const live = { drives: true, when: 100 }; assert.equal(pause([live], 110, 0), 10); assert.equal(pause([null, { ...live, drives: false }], 110, 0), 60); assert.equal(pause([live], 110, 9000), 60); assert.equal(pause([live], 110, 13000), 300); assert.equal(pause([], 1, 0), 60);
});
test("cars glide the short way round", () => {
  const a = { at: at(0), course: 350 }, b = { at: at(100), course: 10 }; assert.equal(Math.round(between(a, b, 0.5).course), 0); assert.ok(Math.abs(between(a, b, 0.5).at[1] - at(50)[1]) < 1e-9); assert.equal(between(null, b, 0.1), b); assert.deepEqual(between(a, b, 9).at, b.at); assert.equal(between({ at: at(-9000), course: 0 }, b, 0), b, "a far jump does not fly over the map");
});
