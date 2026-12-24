// Finds places in East Java from the files in places/ (open data from Overture Maps), so local warungs turn up too.
// tools/build_places.py makes the files and explains them.
import { metres } from "./nav.js";

const words = (text) => text.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase().match(/[a-z0-9]+/g) ?? [];
const files = new Map();
let index;

function read(path) {
  if (!files.has(path)) {
    const job = fetch(new URL("./places/" + path, import.meta.url)).then((r) => { if (!r.ok) throw new Error(r.status); return r.text(); });
    job.catch(() => files.delete(path));
    files.set(path, job.then((text) => text.split("\n").map((line) => {
      const [name, detail, lat, lon, trust, kind] = line.split("\t");
      return { name, detail, at: [Number(lon), Number(lat)], trust: Number(trust), kind, words: words(name) };
    })));
  }
  return files.get(path);
}

async function ready() {
  index ??= fetch(new URL("./places/index.json", import.meta.url)).then((r) => r.json()).then((j) => ({ ...j, common: new Set(j.common), word: new Set(j.word), near: new Set(j.near) })).catch((e) => { index = null; throw e; });
  return index;
}

/** Places in the squares around a point. ring 1 is about 3 km each way. */
async function around([lon, lat], ring) {
  const { near } = await ready(), x = Math.trunc(lon * 50), y = Math.trunc(-lat * 50), names = [];
  for (let i = -ring; i <= ring; i++) for (let k = -ring; k <= ring; k++) if (near.has(`${x + i}_${y + k}`)) names.push(`near/${x + i}_${y + k}.txt`);
  return (await Promise.all(names.map(read))).flat();
}

/** One letter wrong, missing, extra or swapped. */
export function almost(a, b) {
  if (Math.abs(a.length - b.length) > 1) return false;
  let i = 0;
  while (i < a.length && a[i] === b[i]) i++;
  const x = a.slice(i), y = b.slice(i);
  return x.slice(1) === y.slice(1) || x === y.slice(1) || x.slice(1) === y || (x[0] === y[1] && x[1] === y[0] && x.slice(2) === y.slice(2));
}

/** How well a place fits the typed words. 0 is no match. */
export function fit(place, asked, loose = false) {
  const named = place.words.join(" "), whole = asked.join(" ");
  let score = 0;
  for (const [n, w] of asked.entries()) {
    if (place.words.includes(w)) score += 3;
    else if (place.words.some((p) => p.startsWith(w))) score += n === asked.length - 1 ? 2.5 : 1.5;
    else if (loose && w.length > 3 && place.words.some((p) => almost(p, w))) score += 1;
    else if (place.detail.toLowerCase().includes(w)) score += 0.7;
    else return 0;
  }
  // "Pakuwon Mall" itself, then "Pakuwon Mall Surabaya", then the shops in it.
  let start = 0;
  if (named === whole) start = 3;
  else if (named.startsWith(whole)) start = 1.5;
  return score / asked.length + start + asked.length / Math.max(asked.length, place.words.length);
}

/** Best first. Works for places from any source: they only need a name, a detail and a position. */
export function rankPlaces(places, text, here) {
  return rank(places.map((p) => (p.words ? p : { ...p, words: words(p.name), trust: 6 })), words(text), here, true);
}

function rank(places, asked, here, loose) {
  const seen = new Set(), found = [];
  for (const p of places) {
    const score = fit(p, asked, loose), key = p.name + p.at;
    if (!score || seen.has(key)) continue;
    seen.add(key);
    const km = here ? metres(here, p.at) / 1000 : 10;
    found.push([score + p.trust / 9 - Math.log2(1 + km) * 0.35, p]);
  }
  return found.sort((a, b) => b[0] - a[0]).slice(0, 25).map(([, p]) => p);
}

export async function findPlaces(text, here) {
  const asked = words(text);
  if (!asked.length) return [];
  const { word, common } = await ready();
  // The rarest word finds the right file: the longest start that has one.
  const starts = asked.filter((w) => w.length > 2 && !common.has(w)).map((w) => { for (let n = w.length; n > 2; n--) if (word.has(w.slice(0, n))) return w.slice(0, n); return null; }).filter(Boolean);
  const best = starts.sort((a, b) => b.length - a.length)[0];
  const [named, local] = await Promise.all([best ? read(`word/${best}.txt`) : [], here ? around(here, 1) : []]);
  let found = rank([...named, ...local], asked, here, false);
  // Only common words, like "bakso": look further around instead.
  if (found.length < 8 && here && !best) found = rank(await around(here, 4), asked, here, false);
  if (!found.length) found = rank([...named, ...local], asked, here, true);
  return found;
}

export async function findKind(kind, here) {
  let found = [];
  for (const ring of [1, 3, 6]) {
    found = (await around(here, ring)).filter((p) => p.kind === kind && p.trust > 3);
    if (found.length >= 15) break;
  }
  return found.sort((a, b) => metres(here, a.at) - metres(here, b.at)).slice(0, 30);
}
