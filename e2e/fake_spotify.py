"""A stand-in for Spotify's servers, for the end-to-end tests. Nothing here talks to the real Spotify.

python3 e2e/fake_spotify.py [port]      then start a debug build with SPOTIFY_BASE=http://127.0.0.1:<port>
POST /test/<mode> switches behaviour: ok, asleep, idle, computer, busy, premium, expired, down
It also answers like the traffic service of TomTom: any key with "good" in it works, in mode firstout only those with "two" in it.
With "bands" in the key all roads go straight and change their speed every 290 m, so that a route gets several colours.
Its library: 120 liked songs, playlists, albums, artists, a queue and a search. Mode "oldlogin" is a login from before the library was asked for.
GET  /test/log lists the player calls received, so tests can check what the app really sent.
"""
import base64, hashlib, json, struct, sys, time, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

SONGS = [("Night Drive to Suramadu", "The Fixtures", 214), ("A Very Long Song Title That Does Not Fit On One Line Of The Card", "Someone, Someone Else and Friends", 187), ("Hujan", "Test Band", 9)]
LOVED = [(f"Liked Song {n}", "Artist %d" % (n % 7), 180) for n in range(120)]
S = {}

def song_of(uri):
    """The title, artist and length behind an address like spotify:track:l7."""
    kind = uri.split(":")[-1]
    if kind[0] == "s": return SONGS[int(kind[1:]) % 3]
    if kind[0] == "l": return LOVED[int(kind[1:]) % 120]
    return (f"Song {kind}", "Somebody", 200)

def reset(mode="ok"):
    S.update(nolyrics=False, mode=mode, song=0, playing=mode in ("ok", "computer"), at=30.0, since=time.time(), shuffle=False, log=[], codes={}, tokens=set(), refresh="r0", n=0, now=None, queue=["spotify:track:q0", "spotify:track:q1", "spotify:track:q2"], loved={f"spotify:track:l{n}" for n in range(120)}, scopes="")
reset()

def works(key): return 200 if "good" in key and not (S["mode"] == "firstout" and "two" not in key) else 429 if "good" in key else 403

def tile(name, bands):
    """A TomTom flow tile (Mapbox Vector Tile): four roads side by side, from flowing to standing, and a closed one."""
    def num(n):
        out = b""
        while n > 127: out += bytes([n & 127 | 128]); n >>= 7
        return out + bytes([n])
    part = lambda f, d: num(f << 3 | 2) + num(len(d)) + d
    zig = lambda n: num(n * 2 if n >= 0 else -n * 2 - 1)
    levels = [1.0, 0.6, 0.3, 0.1]
    roads = b""
    if bands:
        # Roads everywhere in all four directions, their speed changes every tenth line. Every route finds its own among them.
        for k in range(80):
            x = 40 + k * 50
            for a, b, dx, dy in ((x, 0, 0, 4095), (x, 4095, 0, -4095), (0, x, 4095, 0), (4095, x, -4095, 0)):
                roads += part(2, part(2, num(0) + num(k // 10 % 4)) + num(3 << 3) + num(2) + part(4, num(9) + zig(a) + zig(b) + num(1 << 3 | 2) + zig(dx) + zig(dy)))
    for k in range(0 if bands else 80):
        x = 40 + k * 50
        roads += part(2, part(2, num(0) + num(k % 4)) + num(3 << 3) + num(2) + part(4, num(9) + zig(x) + zig(100) + num(2 << 3 | 2) + zig(10) + zig(1900) + zig(-10) + zig(1900)))
    roads += part(2, part(2, num(1) + num(4)) + num(3 << 3) + num(2) + part(4, num(9) + zig(5) + zig(5) + num(1 << 3 | 2) + zig(90) + zig(0)))
    values = b"".join(part(4, num(3 << 3 | 1) + struct.pack("<d", v)) for v in levels) + part(4, num(7 << 3) + num(1))
    return part(3, num(15 << 3) + num(2) + part(1, b"Traffic flow") + roads + part(3, name) + part(3, b"road_closure") + values + num(5 << 3) + num(4096))

def png(seed):
    # Playlist covers can be any photo: one is wide, one is tall.
    w, h = {"/art/p0": (160, 64), "/art/p1": (64, 160)}.get(seed, (64, 64))
    r, g, b = hashlib.md5(seed.encode()).digest()[:3]
    raw = b"".join(b"\0" + bytes(v for x in range(w) for v in ((r + x * 2) % 256, (g + y) % 256, b)) for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")

class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def out(self, code, body=None, kind="application/json", **head):
        data = b"" if body is None else body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        for k, v in head.items(): self.send_header(k.replace("_", "-"), v)
        for k, v in (("Origin", "*"), ("Headers", "authorization, content-type"), ("Methods", "GET, PUT, POST, DELETE"), ("Expose-Headers", "Retry-After")): self.send_header(f"Access-Control-{'Allow-' if k != 'Expose-Headers' else ''}{k}", v)
        self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
    def fail(self, code, message, reason=None, **head): self.out(code, {"error": {"status": code, "message": message, "reason": reason}}, **head)
    def do_OPTIONS(self): self.out(204)
    def do_GET(self): self.go("GET")
    def do_PUT(self): self.go("PUT")
    def do_POST(self): self.go("POST")
    def do_DELETE(self): self.go("DELETE")

    def go(self, method):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query).items()}
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0)); base = f"http://{self.headers['Host']}"
        if u.path == "/test/log": return self.out(200, S["log"])
        if u.path == "/test/reset": reset(); return self.out(200, {})
        if u.path == "/test/refresh": return self.out(200, {"refresh": S["refresh"]})
        if u.path == "/test/drop": S["tokens"].clear(); return self.out(200, {})
        if u.path.startswith("/test/"):
            # Every player command sets the mode back to ok, so this one is kept apart.
            S["nolyrics"] = u.path == "/test/lyricsdown"
            S["mode"] = "ok" if S["nolyrics"] else u.path[6:]
            if S["mode"] in ("asleep", "idle"): S["playing"] = False
            if S["mode"] == "expired": S["tokens"].clear()
            return self.out(200, {})
        if u.path.startswith("/art/"): return self.out(200, png(u.path), "image/png")
        if u.path == "/oembed":
            id = q["url"].split("/")[-1]
            name = {"37i9dQZEVXcTEST": "Discover Weekly", "37i9dQZF1E35TEST": "Daily Mix 1"}.get(id)
            return self.out(200, {"title": name, "thumbnail_url": f"{base}/art/{id}"}) if name else self.out(404, {})
        if S["mode"] == "down": return self.connection.close()
        if u.path == "/traffic/services/5/incidentDetails":
            if works(q["key"]) != 200: return self.out(works(q["key"]), {})
            west, south, east, north = map(float, q["bbox"].split(",")); x, y = (west + east) / 2, (south + north) / 2
            jam = lambda kind, size, delay, line: {"type": "Feature", "properties": {"iconCategory": kind, "magnitudeOfDelay": size, "delay": delay}, "geometry": {"type": "LineString", "coordinates": line}}
            return self.out(200, {"incidents": [jam(6, 3, 420, [[x - .004, y + .002], [x + .004, y + .002]]), jam(6, 1, 60, [[x + .001, y - .003], [x + .001, y + .003]]), jam(8, 4, None, [[x - .003, y - .002], [x + .003, y - .002]])]})
        if u.path.endswith(("/sitemap-news.xml", "/rss.xml")):
            from datetime import datetime, timedelta, timezone
            row = lambda n, old, title: f"<url><loc>https://news.test/{n}</loc><news:news><news:publication_date>{(datetime.now(timezone.utc) - timedelta(minutes=old)).isoformat(timespec='seconds')}</news:publication_date><news:title>{title}</news:title></news:news></url>"
            rows = [row(1, 12, "Pohon Tumbang di Surabaya Barat, Lalu Lintas Macet Panjang hingga Dua Kilometer"), row(2, 3, "Banjir Rendam Jalan di Bandung"), row(3, 600, "Kecelakaan di Surabaya Pagi Tadi"), row(4, 1, "Pasar Murah di Surabaya")] if u.path == "/news/sitemap-news.xml" or (u.path == "/late/sitemap-news.xml" and S["mode"] == "latenews") else []
            return self.out(200, f'<?xml version="1.0"?><urlset xmlns="a" xmlns:news="b">{"".join(rows)}</urlset>'.encode(), "text/xml")
        if u.path in ("/api/get", "/api/search"):  # LRCLIB
            if S["nolyrics"]: return self.out(503, {})
            timed = {"duration": 214, "plainLyrics": "x", "syncedLyrics": "\n".join(f"[{n // 60:02}:{n % 60:02}.00]Line {n} of the night drive over the long bridge" for n in range(0, 210, 5))}
            words = {"duration": 9, "plainLyrics": "Hujan turun lagi\nDi jalan ini", "syncedLyrics": None}
            hit = timed if q["track_name"].startswith("Night Drive") else words if q["track_name"] == "Hujan" else None
            if u.path == "/api/search": return self.out(200, [hit] if hit else [])
            return self.out(200, hit) if hit else self.out(404, {"code": 404})
        if u.path == "/v1/forecast":
            now = int(time.time()); hour = now - now % 3600; storm = S["mode"] == "storm"
            return self.out(200, {"current": {"time": now, "temperature_2m": 30.4, "weather_code": 2, "is_day": 1}, "hourly": {"time": [hour + 3600 * n for n in range(4)], "temperature_2m": [30, 29.2, 29.2, 28],
                "weather_code": [0, 95, 95, 0] if storm else [95, 1, 1, 95], "is_day": [1, 1, 1, 1], "precipitation_probability": [100, 80, 100, 100] if storm else [100, 0, 0, 100]}})
        if u.path == "/v7/flow":
            if "good" not in q["apiKey"]: return self.out(401, {})
            west, south, east, north = map(float, q["in"].removeprefix("bbox:").split(",")); x, y = (west + east) / 2, (south + north) / 2
            road = lambda speed, dy, sure=.9, **more: {"location": {"length": 2200, "shape": {"links": [{"points": [{"lat": y + dy, "lng": x - .01}, {"lat": y + dy, "lng": x + .01}]}]}}, "currentFlow": {"speed": speed, "freeFlow": 10, "jamFactor": 10 - speed, "confidence": sure, **more}}
            return self.out(200, {"results": [road(9, .001), road(6, .002), road(3, -.001), road(1, -.002), road(10, .003, .5), road(0, -.003, traversability="closed")]})
        if u.path.startswith("/maps/orbis/"): return self.out(200, tile(b"relative_speed", "bands" in q["key"]), "application/x-protobuf") if works(q["key"]) == 200 else self.out(401 if works(q["key"]) == 403 else 429, {})
        if u.path.startswith("/traffic/map/4/tile/flow/relative/") and u.path.endswith(".pbf"):
            return self.out(200, tile(b"traffic_level", "bands" in q["key"]), "application/x-protobuf") if works(q["key"]) == 200 else self.out(works(q["key"]), {})
        if u.path == "/authorize":
            back = q["redirect_uri"]
            assert q["code_challenge_method"] == "S256" and (back == "shotgun-login://callback" or back.startswith("http://127.0.0.1:")), q
            S["n"] += 1; code = f"c{S['n']}"; S["codes"][code] = q["code_challenge"]; S["scopes"] = q["scope"]
            return self.out(302, Location=f"{back}?code={code}&state={q['state']}" + (f"&spotify={base}" if back.startswith("http") else ""))
        if u.path == "/api/token":
            f = {k: v[0] for k, v in parse_qs(raw.decode()).items()}
            if f["grant_type"] == "authorization_code":
                made = base64.urlsafe_b64encode(hashlib.sha256(f["code_verifier"].encode()).digest()).rstrip(b"=").decode()
                if S["codes"].pop(f["code"], None) != made: return self.out(400, {"error": "invalid_grant"})
            elif S["mode"] == "expired" or f["refresh_token"] != S["refresh"]: return self.out(400, {"error": "invalid_grant"})
            S["n"] += 1; token = f"t{S['n']}"; S["tokens"].add(token); S["refresh"] = f"r{S['n']}"
            return self.out(200, {"access_token": token, "refresh_token": S["refresh"], "expires_in": 3600, "token_type": "Bearer", "scope": "user-read-playback-state" if S["mode"] == "oldlogin" else S["scopes"]})
        if (self.headers.get("Authorization") or "")[7:] not in S["tokens"]: return self.fail(401, "The access token expired")
        if S["mode"] == "busy": return self.fail(429, "Too many requests", "QUOTA_EXCEEDED", Retry_After="5")
        path = u.path.removeprefix("/v1")
        if method != "GET": S["log"].append([method, path, q, json.loads(raw or b"{}")])
        def track(uri):
            t, a, d = song_of(uri); return {"id": uri.split(":")[-1], "uri": uri, "type": "track", "name": t, "duration_ms": d * 1000, "artists": [{"name": a, "uri": "spotify:artist:a0"}], "album": {"name": "Album", "uri": "spotify:album:b0", "images": [{"url": f"{base}/art/{uri.split(':')[-1]}"}]}}
        def page(items, most=50):
            size, start = int(q.get("limit", 20)), int(q.get("offset", 0))
            if size > most: return self.fail(400, "Invalid limit")
            more = start + size < len(items)
            return self.out(200, {"items": items[start:start + size], "offset": start, "limit": size, "total": len(items), "next": f"{base}{u.path}?offset={start + size}&limit={size}" if more else None})
        group = lambda kind, n, name, by="Somebody": {"id": f"{kind[0]}{n}", "uri": f"spotify:{kind}:{kind[0]}{n}", "type": kind, "name": name, "images": [{"url": f"{base}/art/{kind[0]}{n}"}], "artists": [{"name": by}], "owner": {"display_name": by}}
        needs = lambda scope: scope in S["scopes"] and S["mode"] != "oldlogin"
        if path in ("/me/tracks", "/me/albums", "/me/library/contains") and not needs("user-library-read"): return self.fail(403, "Insufficient client scope")
        if path == "/me/library" and not needs("user-library-modify"): return self.fail(403, "Insufficient client scope")
        if path == "/me/following" and not needs("user-follow-read"): return self.fail(403, "Insufficient client scope")
        if path == "/me/tracks": return page([{"added_at": "2026-01-01T00:00:00Z", "track": track(f"spotify:track:l{n}")} for n in range(120) if f"spotify:track:l{n}" in S["loved"]])
        if path == "/me/albums": return page([{"album": group("album", n, f"Saved Album {n}")} for n in range(3)])
        if path == "/me/following": return self.out(200, {"artists": {"items": [group("artist", n, f"Followed Artist {n}") for n in range(3)], "next": None, "cursors": {"after": None}, "total": 3}})
        if path == "/me/library/contains": return self.out(200, [x in S["loved"] for x in q["uris"].split(",")]) if len(q["uris"].split(",")) <= 40 else self.fail(400, "Too many ids")
        if path == "/me/library":
            for x in q["uris"].split(","): S["loved"].add(x) if method == "PUT" else S["loved"].discard(x)
            return self.out(200)
        # Playlist 2 belongs to Spotify: it can be played, but its songs are a secret.
        if path == "/playlists/2/items": return self.fail(404, "Not found.")
        if path.startswith("/playlists/") and path.endswith("/items"): return page([{"item": track(f"spotify:track:p{n}")} for n in range(60)] + [{"item": None}, {"is_local": True, "item": {"name": "My own file", "uri": "spotify:local:x", "duration_ms": 1000, "artists": [], "album": {"images": []}}}], 100)
        if path.startswith("/albums/") and path.endswith("/tracks"): return page([{k: v for k, v in track(f"spotify:track:x{n}").items() if k != "album"} for n in range(12)])
        if path == "/search":
            if int(q.get("limit", 5)) > 10: return self.fail(400, "Invalid limit")
            if q["q"] == "nothing": return self.out(200, {k + "s": {"items": [], "next": None} for k in q["type"].split(",")})
            found = {"track": [track(f"spotify:track:f{n}") for n in range(10)], "playlist": [None, group("playlist", 7, "Found Playlist")], "album": [group("album", 8, "Found Album")], "artist": [group("artist", 9, "Found Artist")]}
            return self.out(200, {k + "s": {"items": found[k], "next": None} for k in q["type"].split(",")})
        if path == "/me/player/recently-played":
            if not needs("user-read-recently-played"): return self.fail(403, "Insufficient client scope")
            # Spotify's own mix, the same playlist twice, an album, an artist, the liked songs, and a song played on its own.
            uris = ["spotify:playlist:37i9dQZF1E35TEST", "spotify:playlist:1", "spotify:album:b0", None, "spotify:playlist:1", "spotify:artist:a1", "spotify:user:me:collection"]
            return self.out(200, {"items": [{"track": track(f"spotify:track:p{n}"), "context": {"uri": x} if x else None} for n, x in enumerate(uris)], "next": None})
        if path == "/playlists/1": return self.out(200, group("playlist", 1, "Macet") | {"id": "1", "uri": "spotify:playlist:1"})
        if path.startswith("/playlists/37i9"):
            return self.fail(404, "Not found.")
        if path == "/artists/a1": return self.out(200, group("artist", 1, "Followed Artist 1"))
        if path == "/me/playlists":
            names = ["Tol Surabaya Malang", "Macet", "Galau Malam Minggu", "Road Trip With Everyone 2026", "Podcasts", "Gym"]
            return self.out(200, {"items": [None] + [{"id": str(i), "name": n, "uri": f"spotify:playlist:{i}", "images": None if i == 4 else [{"url": f"{base}/art/p{i}"}]} for i, n in enumerate(names)]})
        if path == "/me/player/devices":
            return self.out(200, {"devices": [] if S["mode"] == "asleep" else [{"id": "mac", "name": "MacBook", "type": "Computer"}, {"id": "phone", "name": "iPhone", "type": "Smartphone", "is_restricted": False}]})
        if S["mode"] == "premium" and method != "GET": return self.fail(403, "Player command failed: Premium required", "PREMIUM_REQUIRED")
        now = time.time()
        if S["playing"]:
            S["at"] += now - S["since"]
            if S["at"] >= SONGS[S["song"]][2]: S["song"] = (S["song"] + 1) % 3; S["at"] = 0
        S["since"] = now
        if path == "/me/player" and method == "GET":
            if S["mode"] in ("asleep", "idle"): return self.out(204)
            uri = S["now"] or f"spotify:track:s{S['song']}"; t, a, d = song_of(uri)
            return self.out(200, {"is_playing": S["playing"], "progress_ms": int(S["at"] * 1000), "shuffle_state": S["shuffle"],
                                  "device": {"id": "mac", "name": "MacBook", "type": "Computer"} if S["mode"] == "computer" else {"id": "phone", "name": "iPhone", "type": "Smartphone"},
                                  "item": {"uri": uri, "id": uri.split(":")[-1], "type": "track", "name": t, "duration_ms": d * 1000, "artists": [{"name": a}], "album": {"images": [{"url": f"{base}/art/s{S['song']}"}]}}})
        if path == "/me/player/queue" and method == "GET":
            if S["mode"] in ("asleep", "idle"): return self.out(200, {"currently_playing": None, "queue": []})
            return self.out(200, {"currently_playing": track(S["now"] or f"spotify:track:s{S['song']}"), "queue": [track(x) for x in S["queue"]]})
        if S["mode"] == "asleep" or (S["mode"] == "idle" and "device_id" not in q): return self.fail(404, "Player command failed: No active device found", "NO_ACTIVE_DEVICE")
        S["mode"] = "ok"
        if path == "/me/player/play": S["playing"] = True; S["at"] = 0 if b"uri" in raw else S["at"]; want = json.loads(raw or b"{}"); S["now"] = (want.get("uris") or [None])[0] or (want.get("offset") or {}).get("uri") or S["now"]
        elif path == "/me/player/queue": S["queue"].insert(0, q["uri"])
        elif path == "/me/player/pause": S["playing"] = False
        elif path == "/me/player/next": S["now"] = None; S["song"] = (S["song"] + 1) % 3; S["at"] = 0; S["playing"] = True
        elif path == "/me/player/previous": S["now"] = None; S["song"] = (S["song"] - 1) % 3; S["at"] = 0; S["playing"] = True
        elif path == "/me/player/seek": S["at"] = int(q["position_ms"]) / 1000
        elif path == "/me/player/shuffle": S["shuffle"] = q["state"] == "true"
        elif path == "/me/player": S["playing"] = True
        else: return self.fail(404, "Not found")
        self.out(204)

if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 9099), H).serve_forever()
