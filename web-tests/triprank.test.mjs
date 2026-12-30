import assert from "node:assert/strict";
import { test } from "node:test";
import { metres } from "../docs/nav.js";
import { Recorder, board, daysLeft, newCode, points, readCode, score, season, tier } from "../docs/triprank.js";

const at = (north) => [112.63, -7.28 + north / 111195];
function drive(speeds, limit = 100) {
  const r = new Recorder(); let north = 0;
  speeds.forEach((v, n) => { north += v; r.add({ at: at(north), accuracy: 5, speed: v, when: 1e12 + n * 1000 }, limit, metres); });
  return r.trip;
}
const flat = (v, n) => Array(n).fill(v);

test("a calm drive scores 100, hard braking and speeding cost points", () => {
  const calm = drive(flat(12, 500)); assert.ok(Math.abs(calm.metres - 5988) < 30); assert.deepEqual([score(calm), calm.brakes, calm.bolts, calm.top], [100, 0, 0, 43]); assert.equal(points(calm), 60);
  const wild = drive([...flat(14, 100), 9, 4, 3, 7, 11, ...flat(14, 100)]); assert.deepEqual([wild.brakes, wild.bolts], [1, 0], "one event in ten seconds"); assert.ok(score(wild) < 95);
  assert.equal(score(drive(flat(30, 300), 80)), 60, "all of it above the limit"); assert.equal(score({ metres: 0 }), 100); assert.ok(score({ metres: 1000, brakes: 50, bolts: 50, fast: 1000 }) >= 0);
});
test("a red light belongs to the drive, walking and bad positions do not", () => {
  const t = drive([...flat(12, 60), ...flat(0, 120), ...flat(12, 60)]); assert.ok(Math.abs(t.metres - 1428) < 40, String(t.metres)); assert.equal(t.end - t.start, 239000);
  assert.equal(drive(flat(1.4, 300)), null); const r = new Recorder(); r.add({ at: at(0), accuracy: 400, speed: 20, when: 1 }, 100, metres); r.add({ at: at(0), accuracy: 5, speed: null, when: 2 }, 100, metres); assert.equal(r.trip, null);
});
test("the season counts this month only, the board forgets old seasons", () => {
  const now = new Date(2027, 1, 10), trips = [{ start: +new Date(2027, 1, 3), end: 0, metres: 10000 }, { start: +new Date(2027, 0, 30), end: 0, metres: 90000 }, { start: +new Date(2027, 1, 4), end: 0, metres: 100 }];
  assert.deepEqual(season(trips, now), { month: "2027-02", metres: 10000, trips: 1, score: 100, points: 100 }); assert.deepEqual(season([], now), { month: "2027-02", metres: 0, trips: 0, score: 0, points: 0 }); assert.equal(daysLeft(now), 18);
  const all = board([{ name: "Old", month: "2027-01", points: 999, metres: 9, trips: 9, score: 9 }, { name: "B", month: "2027-02", points: 5, metres: 1, trips: 1, score: 90 }, { name: "A", month: "2027-02", points: 7, metres: 1, trips: 1, score: 80 }], "points", "2027-02");
  assert.deepEqual(all.map((p) => [p.name, p.points]), [["A", 7], ["B", 5], ["Old", 0]]);
  assert.deepEqual([0, 999, 1000, 50000].map((n) => tier(n).name), ["Bronze", "Bronze", "Silver", "Diamond"]); assert.equal(tier(50000).next, null);
});
test("codes survive typing and links", () => {
  for (let n = 0; n < 200; n++) assert.equal(readCode(newCode()) !== null, true);
  assert.equal(readCode(" abcd-efgh "), "ABCDEFGH"); assert.equal(readCode("https://e-fredrik.github.io/shotgun/?friend=ABCD2345"), "ABCD2345");
  for (const bad of ["", "ABC", "ABCDEFG1", "ABCDEFGO", "ABCDEFGHJ", "<script>"]) assert.equal(readCode(bad), null, bad);
});
