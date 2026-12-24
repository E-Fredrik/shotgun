import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { test } from "node:test";
import { metres } from "../docs/nav.js";

const real = globalThis.fetch;
let asked = [];
globalThis.fetch = async (u) => { u = String(u); if (!u.startsWith("file:")) return real(u); asked.push(u.split("places/")[1]); try { return new Response(await readFile(new URL(u))); } catch { return new Response("", { status: 404 }); } };
const { almost, findKind, findPlaces } = await import("../docs/places.js");
const HERE = [112.6316, -7.285];
const first = async (q, here = HERE) => (await findPlaces(q, here))[0]?.name;

test("finds the places people really look for", async () => {
  for (const [q, want] of [["Bakso Jalil", /^Bakso Jalil$/], ["kopi kenangan", /^Kopi Kenangan/i], ["bakso jal", /^Bakso Jalil$/], ["BAKSO  JALIL!", /^Bakso Jalil$/], ["bakso jalill", /^Bakso Jalil$/], ["pakuwon mall", /Pakuwon Mall/i], ["tunjungan plaza", /Tunjungan Plaza/i], ["universitas ciputra", /Ciputra/i], ["rawon setan", /Rawon Setan/i], ["kebun binatang surabaya", /Kebun Binatang/i]])
    assert.match(await first(q) ?? "nothing", want, q);
});
test("a far city still turns up", async () => assert.match(await first("museum angkut batu") ?? "nothing", /Museum Angkut/i));
test("common words give the nearest ones", async () => {
  const found = await findPlaces("bakso", HERE);
  assert.ok(found.length > 10); assert.ok(found.slice(0, 5).every((p) => /bakso/i.test(p.name) && metres(HERE, p.at) < 6000), found.slice(0, 5).map((p) => p.name + Math.round(metres(HERE, p.at))).join());
});
test("nearby kinds are sorted by distance", async () => {
  for (const kind of ["f", "c", "m", "s", "g", "a"]) { const found = await findKind(kind, HERE), far = found.map((p) => metres(HERE, p.at)); assert.ok(found.length > 4, kind + found.length); assert.deepEqual(far, far.toSorted((a, b) => a - b)); }
});
test("nonsense, symbols and outside the area give nothing and do not fail", async () => {
  for (const q of ["zzxqkjhgfdwq", "", "  ", "🚗", "<<>>", "../../zzqindexx"]) assert.deepEqual(await findPlaces(q, HERE), [], q);
  assert.deepEqual(await findPlaces("bakso", [2.35, 48.85]), []);
});
test("a search downloads little", async () => {
  asked = []; let bytes = 0; await findPlaces("sate klopo ondomohen", HERE);
  for (const f of asked) bytes += (await readFile(new URL("../docs/places/" + f, import.meta.url))).length;
  assert.ok(bytes < 900_000, `${bytes} bytes in ${asked.length} files`);
});
test("spelling helper", () => { assert.ok(almost("jalil", "jalill") && almost("jalil", "jail") && almost("jalil", "jlail") && almost("jalil", "jamil")); assert.ok(!almost("jalil", "jamal")); });
