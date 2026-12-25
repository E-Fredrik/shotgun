// Reads Spotify's answers into what the lists show. No page, no requests, so the tests can run it alone.
const picture = (images) => (images?.[1] ?? images?.[0])?.url;
/** Lists wrap their songs in "item" or "track". A song that is gone is null in there. */
const inside = (row) => (!row ? null : "item" in row ? row.item : typeof row.track === "object" ? row.track : row);

/** cover: for the songs of an album, which come without one. */
export const readSongs = (rows, cover) => (rows ?? []).map(inside).filter((x) => x?.uri).map((x) => ({
  kind: "song", uri: x.uri, title: x.name || "Unknown song", artist: x.artists?.map((a) => a.name).join(", ") || x.show?.name || "",
  art: picture(x.album?.images) ?? picture(x.images) ?? cover, local: x.uri.startsWith("spotify:local:"),
}));

/** Playlists, albums and artists. */
export const readGroups = (rows) => (rows ?? []).map((row) => row?.album ?? row).filter((x) => x?.uri).map((x) => ({
  kind: x.uri.split(":")[1], uri: x.uri, id: x.id ?? x.uri.split(":")[2], title: x.name || "No name", art: picture(x.images),
}));

/** This song and what follows it. Spotify takes 50 at once and no files from a computer. */
export const following = (items, song) => items.slice(items.indexOf(song)).filter((x) => x.kind === "song" && !x.local).slice(0, 50).map((x) => x.uri);
/** Only songs can be liked, no podcasts and no files from a computer. */
export const likeable = (uri) => !!uri?.startsWith("spotify:track:");
