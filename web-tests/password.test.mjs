import assert from "node:assert/strict";
import { test } from "node:test";
import { allowed, isEmail, leaked, nameTrouble, strength, tidyName } from "../docs/password.js";
import { readFriend, total } from "../docs/triprank.js";

const level = (p, ...personal) => strength(p, personal).level;
test("the strength bar sees through easy passwords", () => {
  assert.equal(level(""), 0); assert.equal(strength("abc").label, "Too short"); assert.equal(strength("kucing123").hint, "1 more character");
  for (const easy of ["password123", "P@ssw0rd123", "1234567890", "aaaaaaaaaaaa", "abcdefghijkl", "abcabcabcabc", "qwerty123456", "indonesia2026"]) assert.equal(level(easy), 1, easy);
  assert.equal(level("miaputri_2026!", "miaputri"), 1, "the own name"); assert.equal(level("mia.putri99", "mia.putri@x.id"), 1, "the own email");
  assert.ok(allowed("sunflower7x")); assert.equal(level("kucing hitam makan ikan"), 4); assert.equal(level("gT7#qLx2!vRm"), 4); assert.equal(allowed("日本語のパスワード長い"), true); assert.equal(level("x".repeat(20) + "Kq8$".repeat(30)), 1, "too long");
});
test("usernames", () => {
  for (const ok of ["life", "a_b", "x99", "abcdefghijklmnopqrst"]) assert.equal(nameTrouble(ok), null, ok);
  for (const bad of ["", "ab", "9lives", "_x_", "has space", "émile", "admin", "you", "a".repeat(21), "<b>"]) assert.notEqual(nameTrouble(bad), null, bad);
  assert.equal(tidyName(" @LiFe "), "life"); assert.equal(readFriend("https://x.y/?friend=Life_1&z"), "life_1"); assert.equal(readFriend("Life"), "life");
  assert.ok(isEmail("a.b+c@uc.ac.id")); for (const bad of ["", "a", "a@b", "a b@c.de", "@c.de"]) assert.ok(!isEmail(bad), bad);
});
test("phone and browser are one driver", () => {
  const s = (month, metres, score, points) => ({ month, metres, trips: 1, score, points });
  assert.deepEqual(total([s("2027-01", 1000, 100, 10), s("2027-01", 3000, 60, 18), s("2026-12", 9e6, 1, 1)], "2027-01"), { month: "2027-01", metres: 4000, trips: 2, score: 70, points: 28 });
  assert.deepEqual(total([], "2027-01"), { month: "2027-01", metres: 0, trips: 0, score: 0, points: 0 });
});
test("only the start of the fingerprint leaves, and no answer blocks nobody", async () => {
  let asked; const reply = (text, ok = true) => async (u) => { asked = u; return { ok, text: async () => text }; };
  assert.equal(await leaked("password", reply("1E4C9B93F3F0682250B6CF8331B7EE68FD8:100\r\nAAA:2")), true); assert.equal(asked, "https://api.pwnedpasswords.com/range/5BAA6");
  assert.equal(await leaked("password", reply("1E4C9B93F3F0682250B6CF8331B7EE68FD8:0")), false); assert.equal(await leaked("password", reply("", false)), false); assert.equal(await leaked("password", async () => { throw new Error(); }), false);
});
