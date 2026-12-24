"""Builds the place index of the web version from Overture Maps (open data, no key).

    python3 -m venv .venv && .venv/bin/pip install duckdb && .venv/bin/python tools/build_places.py

docs/places/near/<x>_<y>.txt  every place, in squares of 0.02 degrees (about 2 km). For "food near me" and common words like "bakso".
docs/places/word/<start>.txt  places by the start of each word in the name. For rarer words like "jalil".
                              Only places with trust 5 and up, to keep it small.
docs/places/index.json        which files exist.
One place per line: name, address, latitude, longitude, trust 0-9, kind. Tab separated.
"""
import collections, json, pathlib, re, shutil, sys, unicodedata
import duckdb

RELEASE = "2026-12-16.0"
BOX = (110.85, -8.85, 114.65, -6.70)  # East Java and Madura
COMMON = 2500      # words in more places than this are looked up by area instead
PER_FILE = 1500
BEST = 200         # kept in a file that is split further, for when only the first letters are typed
TRUSTED = 5        # less trusted places are only found near you
OUT = pathlib.Path(__file__).parent.parent / "docs/places"
KINDS = {"f": "restaurant|eatery|food|diner|bakery|bar_|noodle|chicken|seafood|dessert|ice_cream|juice|canteen", "c": "cafe|coffee|tea_", "g": "gas_station|fuel",
         "p": "parking", "a": "atm|bank", "t": "toilet|restroom", "m": "worship|mosque", "h": "hospital|clinic|pharmacy|health|doctor", "s": "convenience|supermarket|grocery|mall|shopping_center"}

def words(text):
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode().lower()
    return re.findall(r"[a-z0-9]+", text)

def clean(text): return re.sub(r"\s+", " ", text or "").strip(" ,-.")

db = duckdb.connect(sys.argv[1] if len(sys.argv) > 1 else ":memory:")
if not db.execute("select count(*) from information_schema.tables where table_name = 'p'").fetchone()[0]:
    db.execute("install httpfs; load httpfs; set s3_region = 'us-west-2'; set threads = 16")
    db.execute(f"""create table p as select names.primary n, basic_category cat, taxonomy.primary tax, confidence conf, addresses[1].freeform a, addresses[1].locality l,
        operating_status os, (bbox.xmin + bbox.xmax) / 2 x, (bbox.ymin + bbox.ymax) / 2 y from read_parquet('s3://overturemaps-us-west-2/release/{RELEASE}/theme=places/type=place/*')
        where bbox.xmin between {BOX[0]} and {BOX[2]} and bbox.ymin between {BOX[1]} and {BOX[3]}""")

places, seen = [], set()
rows = db.execute(f"select n, a, l, x, y, conf, coalesce(cat, '') || ' ' || coalesce(tax, '') from p where conf >= 0.3 and coalesce(os, 'open') = 'open' and x between {BOX[0]} and {BOX[2]} and y between {BOX[1]} and {BOX[3]} order by conf desc").fetchall()
for name, street, town, x, y, conf, cat in rows:
    name, street, town = clean(name)[:70], clean(street), clean(town)
    found = words(name)
    # The same place often comes twice from different sources.
    key = ("".join(found), round(x, 3), round(y, 3))
    if not found or key in seen: continue
    seen.add(key)
    if town and town.lower() in street.lower(): town = ""
    street = re.sub(r"^[\d-]{1,3}, ", "", street)  # leftovers like "9-, Jl. Taman Apsari"
    address = ", ".join(t for t in (street[:60], town) if t)
    kind = next((k for k, pattern in KINDS.items() if re.search(pattern, cat)), "")
    places.append(("\t".join((name, address, f"{y:.5f}", f"{x:.5f}", str(min(9, int(conf * 10))), kind)), set(found), f"{int(x * 50)}_{int(-y * 50)}"))

shutil.rmtree(OUT, ignore_errors=True)
for d in ("near", "word"): (OUT / d).mkdir(parents=True)
squares = collections.defaultdict(list)
count = collections.Counter(w for _, found, _ in places for w in found)
common = {w for w, n in count.items() if n > COMMON}
starts = collections.defaultdict(list)
for line, found, square in places:
    squares[square].append(line)
    if int(line.split("\t")[4]) < TRUSTED: continue
    for start in {w[:3] for w in found - common if len(w) > 2 and not w.isdigit()}: starts[start].append((line, found))

def write(start, items):
    """Too many places for one file: keep the best under this start and split the rest by one more letter."""
    (OUT / "word" / f"{start}.txt").write_text("\n".join(line for line, _ in (items if len(items) <= PER_FILE else items[:BEST])))
    files.append(start)
    if len(items) <= PER_FILE: return
    longer = collections.defaultdict(list)
    for item in items:
        for w in {w[:len(start) + 1] for w in item[1] - common if w.startswith(start) and len(w) > len(start)}: longer[w].append(item)
    for w, more in longer.items(): write(w, more)

files = []
for start, items in starts.items(): write(start, items)
for square, lines in squares.items(): (OUT / "near" / f"{square}.txt").write_text("\n".join(lines))
(OUT / "index.json").write_text(json.dumps({"release": RELEASE, "box": BOX, "common": sorted(common), "word": sorted(files), "near": sorted(squares)}, separators=(",", ":")))
size = lambda d: sum(f.stat().st_size for f in (OUT / d).iterdir())
print(len(places), "places,", len(common), "common words,", len(files), "word files", size("word") // 1024, "KB,", len(squares), "squares", size("near") // 1024, "KB, biggest square", max(map(len, squares.values())))
