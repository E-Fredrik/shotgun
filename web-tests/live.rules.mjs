// Who may see and write a car. `npm run rules` uses the emulator on this computer, `node live.rules.mjs` the real server. Leaves nothing behind.
import assert from "node:assert/strict";
import { Friends } from "../docs/triprank.js";
const local = process.env.FIRESTORE_EMULATOR_HOST, auth = process.env.FIREBASE_AUTH_EMULATOR_HOST;
const fetcher = (url, o) => fetch(local ? url.replace("https://firestore.googleapis.com", `http://${local}`).replace("https://identitytoolkit.googleapis.com", `http://${auth}/identitytoolkit.googleapis.com`).replace("https://securetoken.googleapis.com", `http://${auth}/securetoken.googleapis.com`) : url, o);
const tag = Math.random().toString(36).slice(2, 9), PASS = "kucing hitam makan ikan " + tag;
const seat = async (n) => { let v = null; const f = new Friends({ get: () => v, set: (x) => (v = x) }, "device000" + n, fetcher); f.sendCheck = async () => {}; await f.register({ name: `t_${n}_${tag}`, car: "", email: `shotgun-test-${tag}-${n}@example.com`, password: PASS }, { month: "2027-01", metres: 0, trips: 0, score: 0, points: 0 }); return f; };
const no = (what, action) => assert.rejects(action, (e) => e.status === 403, what), at = () => Math.round(Date.now() / 1000);
const car = (more = {}) => ({ at: at(), drives: 1, shape: "van", colour: "red", lat: -728000, lon: 11263000, course: 90, ...more }), all = [];
try {
  for (const n of ["a", "b", "x"]) all.push(await seat(n));
  const [a, b, x] = all; await a.invite(b.me.name); await b.accept(a.uid);
  assert.equal(await b.readCar(a.uid), null, "nothing before it is shared"); await a.sendCar(car()); assert.deepEqual({ ...await b.readCar(a.uid), at: 0 }, car({ at: 0 })); assert.equal((await a.readCar(a.uid)).shape, "van");
  await no("a stranger looks", () => x.docs(`/players/${a.uid}/live/now`)); await no("a friend lists", () => b.docs(`/players/${a.uid}/live`)); await no("looking without an account", () => fetcher(`https://firestore.googleapis.com/v1/${a.root}/players/${a.uid}/live/now`).then((r) => { if (!r.ok) throw { status: r.status }; }));
  const put = (f, uid, d, id = "now") => f.commit({ update: { name: f.name(`players/${uid}/live/${id}`), fields: Object.fromEntries(Object.entries(d).map(([k, v]) => [k, typeof v === "number" ? { integerValue: String(v) } : { stringValue: v }])) } });
  await no("a friend moves my car", () => put(b, a.uid, car())); await no("a stranger moves my car", () => put(x, a.uid, car())); await no("a stranger deletes it", () => x.commit({ delete: x.name(`players/${a.uid}/live/now`) })); await no("keeping a trail", () => put(a, a.uid, car(), "before"));
  for (const [what, d] of Object.entries({ "a speed": car({ speed: 90 }), "half a place": { at: at(), drives: 1, shape: "van", colour: "red", lat: 1 }, "off the earth": car({ lat: 9900000 }), "the future": car({ at: at() + 9000 }), "a book as destination": car({ goal: "x".repeat(61), goalLat: 1, goalLon: 1 }), "a destination without a place": car({ goal: "Batu" }), "text as a place": car({ lat: "here" }), "nothing": {} })) await no(what, () => put(a, a.uid, d));
  await a.sendCar({ at: at(), drives: 0, shape: "van", colour: "red" }); assert.ok(!("lat" in await b.readCar(a.uid)), "near home the last place is gone too"); await a.sendCar(car({ goal: "Batu", goalLat: -787000, goalLon: 11252000 })); assert.equal((await b.readCar(a.uid)).goal, "Batu");
  await a.remove(b.uid); await no("somebody who was a friend", () => b.docs(`/players/${a.uid}/live/now`)); await b.invite(a.me.name); await a.accept(b.uid); assert.ok(await b.readCar(a.uid));
  await a.dropCar(); assert.equal(await b.readCar(a.uid), null, "off is off"); await a.dropCar(); await a.sendCar(car()); const uid = a.uid; await a.deleteAccount(PASS); assert.equal(await b.readCar(uid), null, "gone with the account");
  if (local) { const r = await fetch(`http://${local}/v1/${b.root}/players/${uid}/live/now`, { headers: { Authorization: "Bearer owner" } }); assert.equal(r.status, 404, "really deleted"); }
  console.log("ok, rules for cars on", local ? "the emulator" : "the real server");
} finally { for (const f of all) if (f.me) await f.deleteAccount(PASS).catch((e) => console.log("left behind:", f.me?.email, e.message)); }
