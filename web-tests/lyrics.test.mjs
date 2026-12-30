import assert from "node:assert/strict";
import { test } from "node:test";
import { best, lineAt, parse } from "../docs/lyrics.js";

test("lyrics with times are read, sorted and followed", () => {
  const all = parse("[ar:Someone]\n[00:12.50]Second\r\n[00:05]First\n[01:02.5][00:20.00] Again \n[00:15.00]\nno time");
  assert.deepEqual(all, [{ at: 5, text: "First" }, { at: 12.5, text: "Second" }, { at: 15, text: "" }, { at: 20, text: "Again" }, { at: 62.5, text: "Again" }]);
  assert.deepEqual([0, 5, 12, 13, 500].map((t) => lineAt(all, t)), [-1, 0, 0, 1, 4]);
  assert.deepEqual(parse(null), []); assert.deepEqual(parse(""), []);
});

test("the recording as long as the song wins, a remix only lends its words", () => {
  const remix = { duration: 263, plainLyrics: "words", syncedLyrics: "[00:01.00]remix" }, right = { duration: 201, syncedLyrics: "[00:01.00]right" };
  assert.equal(best([remix, right], 200).lines[0].text, "right");
  assert.deepEqual(best([remix], 200), { lines: [], plain: "words" });
  assert.equal(best([], 200), null); assert.equal(best([{ duration: 200 }], 200), null);
});
