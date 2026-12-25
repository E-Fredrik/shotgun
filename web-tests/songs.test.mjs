import assert from "node:assert/strict";
import { test } from "node:test";
import { following, likeable, readGroups, readSongs } from "../docs/songs.js";

const song = (n, more = {}) => ({ uri: `spotify:track:${n}`, name: `Song ${n}`, artists: [{ name: "A" }, { name: "B" }], album: { images: [{ url: "big" }, { url: "middle" }, { url: "small" }] }, ...more });

test("songs come out of every wrapping, and what is gone is left out", () => {
  const plain = song(1);
  for (const rows of [[plain], [{ track: plain }], [{ item: plain }], [{ ...plain, track: true }]]) assert.deepEqual(readSongs(rows), [{ kind: "song", uri: "spotify:track:1", title: "Song 1", artist: "A, B", art: "middle", local: false }]);
  assert.deepEqual(readSongs([null, { item: null }, { track: null }, { item: {} }, undefined]), []);
  assert.deepEqual(readSongs(undefined), []); assert.deepEqual(readSongs(null), []);
});
test("a song without a cover takes the one of its album, a podcast has its show", () => {
  const { album, ...bare } = song(2);
  assert.equal(readSongs([bare], "cover")[0].art, "cover"); assert.equal(readSongs([bare])[0].art, undefined);
  assert.equal(readSongs([song(3, { album: { images: [] } })], "cover")[0].art, "cover"); assert.equal(readSongs([song(3, { album: { images: [{ url: "only" }] } })])[0].art, "only");
  assert.deepEqual(readSongs([{ item: { uri: "spotify:episode:e", name: "Talk", images: [{ url: "e" }], show: { name: "Show" } } }]).map((x) => [x.artist, x.art]), [["Show", "e"]]);
});
test("files from a computer play in their playlist, but can not be liked or queued", () => {
  const [file] = readSongs([{ is_local: true, item: { uri: "spotify:local:x", id: null, name: "", artists: [], album: { images: [] } } }]);
  assert.ok(file.local); assert.equal(file.title, "Unknown song"); assert.ok(!likeable(file.uri)); assert.ok(!likeable("spotify:episode:e")); assert.ok(!likeable(undefined)); assert.ok(likeable("spotify:track:1"));
});
test("groups: albums are wrapped, some are null, some have no picture", () => {
  const list = { id: "7", uri: "spotify:playlist:7", name: "Macet", images: null };
  assert.deepEqual(readGroups([null, list]), [{ kind: "playlist", uri: "spotify:playlist:7", id: "7", title: "Macet", art: undefined }]);
  assert.equal(readGroups([{ album: { uri: "spotify:album:9", name: "X", images: [{ url: "p" }] } }])[0].id, "9"); assert.deepEqual(readGroups(undefined), []);
});
test("a tap plays that song and at most 49 after it, without files and headings", () => {
  const items = [{ kind: "head" }, ...readSongs([song(0), { item: { uri: "spotify:local:x" } }, ...Array.from({ length: 80 }, (_, n) => song(n + 1))]), { kind: "playlist", uri: "spotify:playlist:1" }];
  assert.deepEqual(following(items, items[1]).slice(0, 2), ["spotify:track:0", "spotify:track:1"]); assert.equal(following(items, items[1]).length, 50); assert.deepEqual(following(items, items.at(-2)), ["spotify:track:80"]);
});
