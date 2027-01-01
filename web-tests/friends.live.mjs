// Real accounts on the real server, and somebody who tries what is not allowed. Leaves nothing behind. node friends.live.mjs
import assert from "node:assert/strict";
import { Friends, PROJECT, explain } from "../docs/triprank.js";
const tag = Math.random().toString(36).slice(2, 9), PASS = "kucing hitam makan ikan " + tag;
const seat = (device) => { let v = null; const f = new Friends({ get: () => v, set: (x) => (v = x) }, device); f.sendCheck = async () => {}; return f; };
const now = (points, metres = 1000) => ({ month: "2027-01", metres, trips: 1, score: 90, points });
const no = (what, action) => assert.rejects(action, (e) => e.status === 403, what), fails = (code, action) => assert.rejects(action, (e) => { assert.equal(e.code, code); assert.ok(!/did not accept/.test(explain(e)), code + " has words"); return true; });
const mail = (n) => `shotgun-test-${tag}-${n}@example.com`, a = seat("aaaaaaaa1"), b = seat("bbbbbbbb1"), x = seat("xxxxxxxx1"), name = (n) => `t_${n}_${tag}`;
const all = [a, b, x];
try {
  assert.equal(await a.isFree(name("a")), true); await fails("BAD_NAME", () => a.register({ name: "admin", car: "", email: mail("a"), password: PASS }, now(1))); await fails("LEAKED", () => a.register({ name: name("a"), car: "", email: mail("a"), password: "password1234" }, now(1))); assert.equal(a.me, null, "nothing was made");
  await fails("PASSWORD_DOES_NOT_MEET_REQUIREMENTS", () => a.id("signUp", { email: mail("z"), password: "Zx9#q", returnSecureToken: true }));
  await a.register({ name: name("a"), car: "Mobilio", email: mail("a"), password: PASS }, now(10)); await b.register({ name: name("b"), car: "", email: mail("b"), password: PASS }, now(20)); await x.register({ name: name("x"), car: "", email: mail("x"), password: PASS }, now(0));
  assert.ok(!JSON.stringify(a.me).includes(PASS), "the password is not kept"); await fails("NAME_TAKEN", () => seat("c").register({ name: name("a"), car: "", email: mail("c"), password: PASS }, now(1))); await fails("EMAIL_EXISTS", () => seat("c").register({ name: name("c"), car: "", email: mail("a"), password: PASS }, now(1)));
  await assert.rejects(() => fetch(`https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=x`).then((r) => { if (!r.ok) throw new Error(); }));
  // Names.
  await fails("NAME_TAKEN", () => x.claim(name("a"), "", now(1))); await no("taking a name by hand", () => x.commit({ update: { name: x.name(`usernames/${name("a")}`), fields: { uid: { stringValue: x.uid } } } })); await no("collecting names", () => x.commit({ update: { name: x.name(`usernames/${name("spare")}`), fields: { uid: { stringValue: x.uid } } } }));
  const me = (n) => ({ fields: Object.fromEntries(Object.entries({ name: n, car: "", ...now(1) }).map(([k, v]) => [k, typeof v === "number" ? { integerValue: String(v) } : { stringValue: v }])) });
  await no("calling oneself like somebody else", () => x.commit({ update: { name: x.name(`players/${x.uid}`), ...me(name("a")) } })); await no("deleting the name of somebody else", () => x.commit({ delete: x.name(`usernames/${name("a")}`) })); await no("giving the name away but keeping it", () => x.commit({ delete: x.name(`usernames/${name("x")}`) }));
  await no("keeping both names", () => x.commit({ update: { name: x.name(`usernames/${name("x2")}`), fields: { uid: { stringValue: x.uid } } } }, { update: { name: x.name(`players/${x.uid}`), ...me(name("x2")) } }));
  await no("a reserved name", () => x.commit({ update: { name: x.name("usernames/support"), fields: { uid: { stringValue: x.uid } } } }, { update: { name: x.name(`players/${x.uid}`), ...me("support") } }, { delete: x.name(`usernames/${name("x")}`) })); await no("listing names", () => x.docs("/usernames"));
  await x.claim(name("x2"), "Jazz", now(0)); assert.equal(await a.isFree(name("x")), true, "the old name is free again"); assert.equal(await a.isFree(name("x2")), false); assert.equal(x.me.car, "Jazz");
  // Friends.
  await no("a stranger reads a player", () => x.docs(`/players/${a.uid}`)); await no("a stranger reads the devices", () => x.docs(`/players/${a.uid}/devices`)); await no("listing players", () => x.docs("/players")); await no("a request under a wrong name", () => x.commit({ update: { name: x.name(`players/${b.uid}/requests/${x.uid}`), fields: { name: { stringValue: name("a") } } } }));
  await no("accepting without being asked", () => x.accept(a.uid)); assert.equal(await a.invite(name("a")), "self"); assert.equal(await a.invite("nobody_here_1"), "unknown"); assert.equal(await a.invite(name("b")), "sent"); await no("asked is not accepted yet", () => a.docs(`/players/${b.uid}`));
  assert.deepEqual((await b.load()).requests.map((r) => r.name), [name("a")]); await b.accept(a.uid); assert.deepEqual((await b.load()).players.map((p) => [p.name, p.points, p.car]), [[name("a"), 10, "Mobilio"]]);
  // The same person on a second device: the kilometres add up.
  const a2 = seat("aaaaaaaa2"); all.push(a2); await fails("INVALID_LOGIN_CREDENTIALS", () => a2.logIn(mail("a"), "wrong password 1")); await fails("INVALID_LOGIN_CREDENTIALS", () => a2.logIn(mail("nobody"), PASS)); await a2.logIn(mail("a"), PASS); assert.equal(a2.me.name, name("a")); assert.equal(a2.me.verified, false);
  await a.publish(now(10, 1000)); assert.deepEqual(await a2.publish(now(5, 3000)), { month: "2027-01", metres: 4000, trips: 2, score: 90, points: 15 }); assert.equal((await b.load()).players[0].points, 15); await no("a score above 100", () => a.publish({ ...now(1), score: 101 }));
  // Password.
  const NEW = "sapi biru naik sepeda " + tag; await fails("INVALID_LOGIN_CREDENTIALS", () => a.changePassword("wrong password 1", NEW)); await fails("LEAKED", () => a.changePassword(PASS, "password1234")); await new Promise((r) => setTimeout(r, 1500)); await a.changePassword(PASS, NEW); assert.equal((await a.load()).players.length, 1, "goes on here");
  a2.token = null; await fails("LOGGED_OUT", () => a2.load()); assert.equal(a2.me, null, "the other device is logged out"); await fails("INVALID_LOGIN_CREDENTIALS", () => a2.logIn(mail("a"), PASS)); await a2.logIn(mail("a"), NEW);
  // The end.
  await fails("INVALID_LOGIN_CREDENTIALS", () => a.deleteAccount(PASS)); assert.ok(a.joined, "still there"); const gone = a.uid; await a.deleteAccount(NEW); assert.equal(a.me, null); assert.equal(await b.isFree(name("a")), true); assert.equal((await b.load()).players.length, 0); await no("nothing to read", () => b.docs(`/players/${gone}`)); await fails("INVALID_LOGIN_CREDENTIALS", () => a.logIn(mail("a"), NEW));
  a2.token = null; await fails("LOGGED_OUT", () => a2.load());
  console.log("ok, all of it on", PROJECT);
} finally { for (const f of all) if (f.me) await f.deleteAccount(PASS).catch((e) => console.log("left behind:", f.me?.email, e.message)); }
