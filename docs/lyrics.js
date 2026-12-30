// The words of a song, from LRCLIB: free, no key, no login. Pure but for `ask`. Mirrors Lyrics.swift: change both.

/** "[01:02.50]Some words". A line that is sung twice can have two times in front. */
export function parse(text) {
  const lines = [];
  for (const row of (text ?? "").split(/\r?\n/)) {
    const times = [];
    let rest = row, hit;
    while ((hit = /^\s*\[(\d+):(\d+(?:\.\d+)?)\]/.exec(rest))) { times.push(hit[1] * 60 + +hit[2]); rest = rest.slice(hit[0].length); }
    for (const at of times) lines.push({ at, text: rest.trim() });
  }
  return lines.sort((a, b) => a.at - b.at);
}

/** The line being sung, -1 before the first one. */
export const lineAt = (lines, time) => lines.findLastIndex((l) => l.at <= time);

const read = (r) => { const lines = parse(r.syncedLyrics), plain = (r.plainLyrics ?? "").trim(); return lines.length || plain ? { lines, plain } : null; };

/** Of several recordings the one as long as this song: the words of a remix come at other times. */
export function best(all, duration) {
  const off = (r) => Math.abs((r.duration ?? 0) - duration);
  const near = all.filter((r) => !(duration > 0) || off(r) <= 3).sort((a, b) => off(a) - off(b));
  const timed = near.map(read).find((w) => w?.lines.length);
  if (timed) return timed;
  // Without times any recording has the right words.
  const words = [...near, ...all].map(read).find((w) => w?.plain);
  return words ? { lines: [], plain: words.plain } : null;
}

/** { lines, plain } or { note }, with again: true when there was no connection. */
export async function ask(track, base = "https://lrclib.net") {
  const offline = { note: "No connection. Lyrics come when it is back.", again: true };
  // Undefined: no answer. Null: the service does not know the song.
  const get = async (path, query) => {
    const r = await fetch(`${base}${path}?${new URLSearchParams(query)}`, { signal: AbortSignal.timeout(15000), referrerPolicy: "no-referrer" }).catch(() => null);
    if (r?.ok) return r.json().catch(() => null);
    return r?.status === 404 || r?.status === 400 ? null : undefined;
  };
  const hit = await get("/api/get", { track_name: track.title, artist_name: track.artist, ...(track.duration > 0 ? { duration: Math.round(track.duration) } : {}) });
  if (hit === undefined) return offline;
  if (hit?.instrumental) return { note: "No words, only music" };
  const exact = hit && read(hit);
  if (exact?.lines.length) return exact;
  // Spotify writes "Words (feat. Zara Larsson)" and all artists, others only "Words" and the first one.
  const more = await get("/api/search", { track_name: track.title.replace(/\s*[([].*$|\s+-\s.*$/, "") || track.title, artist_name: track.artist.split(", ")[0] });
  return best([...(hit ? [hit] : []), ...(Array.isArray(more) ? more : [])], track.duration) ?? (more === undefined ? offline : { note: "No lyrics found for this song" });
}
