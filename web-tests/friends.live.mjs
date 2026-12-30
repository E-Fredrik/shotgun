// Two real players on the real server, and somebody who tries what is not allowed. Leaves nothing behind. node friends.live.mjs
import assert from "node:assert/strict";
import { Friends, PROJECT } from "../docs/triprank.js";
const player = () => { let v = null; return new Friends({ get: () => v, set: (x) => (v = x) }); };
const now = (points) => ({ month: "2027-01", metres: 1000, trips: 1, score: 90, points });
const no = async (what, action) => assert.rejects(action, (e) => e.status === 403, what);
const [a, b, x] = [player(), player(), player()];
await Promise.all([a.join({ name: "Test A", car: "Mobilio" }, now(10)), b.join({ name: "Test B", car: "" }, now(20)), x.join({ name: "Test X", car: "" }, now(0))]);
const code = (f) => f.keep.get().code;
try {
  assert.equal(await a.invite(code(a)), "self"); assert.equal(await a.invite("ZZZZZZZZ"), "unknown");
  await no("a stranger reads a player", () => x.docs(`/players/${a.uid}`)); await no("listing players", () => x.docs("/players")); await no("listing codes", () => x.docs("/codes"));
  await no("a stranger makes himself a friend", () => x.commit({ update: { name: x.name(`players/${a.uid}/friends/${x.uid}`), fields: {} } }));
  await no("accepting without being asked", () => x.accept(a.uid));
  assert.equal(await a.invite(code(b)), "sent"); assert.equal(await a.invite(code(b)), "sent", "asking twice is fine"); await no("asked is not accepted yet", () => a.docs(`/players/${b.uid}`)); await no("the one who asks can not accept", () => a.accept(b.uid));
  let mine = await b.load(); assert.deepEqual(mine.requests.map((r) => [r.uid, r.name]), [[a.uid, "Test A"]]);
  await b.accept(a.uid); mine = await b.load(); assert.deepEqual([mine.requests.length, mine.players.map((p) => [p.name, p.points, p.car])], [0, [["Test A", 10, "Mobilio"]]]);
  const theirs = await a.load(); assert.deepEqual(theirs.players.map((p) => [p.name, p.points]), [["Test B", 20]]);
  await a.publish(now(77)); assert.equal((await b.load()).players[0].points, 77);
  await no("writing for somebody else", () => b.commit({ update: { name: b.name(`players/${a.uid}`), fields: {} } })); await no("reading requests of others", () => x.docs(`/players/${b.uid}/requests`));
  await no("a score above 100", () => a.publish({ ...now(1), score: 101 })); await no("extra fields", () => a.publish({ ...now(1), home: "x" })); await no("a stolen code", () => x.commit({ update: { name: x.name(`codes/${code(a)}`), fields: { uid: { stringValue: x.uid } } } }));
  await no("a very long name", () => x.commit({ update: { name: x.name(`players/${b.uid}/requests/${x.uid}`), fields: { name: { stringValue: "y".repeat(500) } } } }));
  // A new page with the saved login goes on as the same person.
  a.token = null; assert.equal((await a.load()).players.length, 1);
  await a.remove(b.uid); assert.equal((await a.load()).players.length, 0); assert.equal((await b.load()).players.length, 0); await no("gone after removing", () => b.docs(`/players/${a.uid}`));
  console.log("ok, all of it on", PROJECT);
} finally { for (const f of [a, b, x]) { const uid = f.uid; await f.leave(); assert.equal(f.joined, false, uid); } }
