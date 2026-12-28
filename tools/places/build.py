#!/usr/bin/env python3
"""Starter places for the Daijin map, from Overture Maps and OpenStreetMap.

    python3 tools/places/build.py pull                     # download into .cache/ (keeps what is there)
    python3 tools/places/build.py build                    # match, score, pick, apply editorial.json, write JSON
    python3 tools/places/build.py find chennai amethyst "ratna cafe"   # every row of both sources for a name

Python 3 standard library only; the DuckDB CLI reads the Overture parquet files.
Nothing here uses Apple, Google, Zomato, Swiggy or Instagram, and nothing is scraped.
"""
import collections
import csv
import difflib
import json
import math
import os
import re
import shutil
import subprocess
import sys
import time
import unicodedata
import urllib.parse
import urllib.request

# ---- Pinned inputs. Change these, then run `pull` and `build` again. ----
OVERTURE_RELEASE = "2026-12-16.0"   # s3://overturemaps-us-west-2/release/<this>/theme=places/type=place/
OSM_DATE = "2026-12-24"             # the day (UTC) the OpenStreetMap pull in .cache/ was made
GENERATED = "2026-12-25"            # written into the output files

CITIES = {  # bbox = south, west, north, east; area = the city's OSM relation id + 3600000000
    "chennai": {"prefix": "che", "bbox": (12.80, 80.10, 13.24, 80.35), "area": 3601766358},
    "bengaluru": {"prefix": "blr", "bbox": (12.80, 77.40, 13.24, 77.80), "area": 3607902476},
}
OVERPASS = [  # the public servers fail often, so each is tried in turn, several rounds
    "https://overpass-api.de/api/interpreter",
    "https://overpass.private.coffee/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]
USER_AGENT = "places-pipeline/1.0"

# ---- Rules ----
DUPLICATE_M = 150      # same normalised name within this distance is one place
MATCH_M = 200          # an Overture row and an OSM element this close with a similar name are one place
AGREE_M = 60           # ...but only pairs this close are picked without a person saying so
MIN_CONFIDENCE = 0.5   # Overture confidence below this never enters by itself
CHAIN_CAP = 3          # outlets of one chain per city
CHAIN_MIN = 3          # a name seen at this many separate spots in a city is a chain
AUTO_TARGET = {"chennai": 300, "bengaluru": 250}   # picked before the editorial pass removes some
HOOD_CAP = 12          # automatic picks per neighbourhood, so one area does not take the map
CATEGORY_SHARE = {"restaurant": 0.45, "cafe": 0.30}   # at most this share of the automatic picks
HOOD_PREFER_M = 2500   # a suburb or quarter node this close names the area; else the nearest node of any kind

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, ".cache")
OUT = os.path.join(HERE, "..", "..", "Daijin", "Resources", "Places")
STOP = {"the", "restaurant", "restaurants", "hotel", "and", "pure", "veg", "vegetarian", "family",
        "sri", "shri", "shree", "sree", "new", "pvt", "ltd"}
GENERIC = {"cafe", "coffee", "tea", "chai", "bar", "pub", "cake", "cakes", "bakery", "bakers", "sweets", "juice", "mess",
           "food", "foods", "kitchen", "pizza", "biryani", "chicken", "stall", "shop", "store", "house", "point", "corner"}


# ---------------------------------------------------------------- helpers

def norm(name):
    """Lowercase, no accents or punctuation, without filler words. check.py has the same function."""
    s = unicodedata.normalize("NFKD", name.lower())
    s = "".join(c for c in s if not unicodedata.combining(c))
    s = s.replace("&", " and ").replace("'", "").replace("\u2019", "")
    words = re.sub(r"[^a-z0-9]+", " ", s).split()
    return " ".join(w for w in words if w not in STOP) or " ".join(words)


def metres(a_lat, a_lon, b_lat, b_lon):
    return math.hypot((a_lat - b_lat) * 111_320, (a_lon - b_lon) * 111_320 * math.cos(math.radians(a_lat)))


def similar(a, b):
    """Two normalised names that mean the same shop: every word of the shorter one is, give or take a typo,
    a word of the longer one ("anjappar" and "anjappar chettinad"), or they differ only in spacing."""
    if a == b or a.replace(" ", "") == b.replace(" ", ""):
        return True
    short, long = sorted((a.split(), b.split()), key=len)
    if len(short) < len(long) and (len("".join(short)) < 4 or all(w in GENERIC for w in short)):
        return False   # "Cafe" is not "Cafe Mezzuna"
    return all(any(difflib.SequenceMatcher(None, w, x).ratio() >= 0.8 for x in long) for w in short)


class Grid:
    """Rows bucketed in cells of about 280 m, to find neighbours without comparing everything."""

    def __init__(self, rows=()):
        self.cells = collections.defaultdict(list)
        for r in rows:
            self.add(r)

    def add(self, r):
        self.cells[(int(r["lat"] * 400), int(r["lon"] * 400))].append(r)

    def near(self, lat, lon, limit):
        x, y = int(lat * 400), int(lon * 400)
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for r in self.cells.get((x + dx, y + dy), ()):
                    d = metres(lat, lon, r["lat"], r["lon"])
                    if d <= limit:
                        yield d, r


def inside(city, lat, lon):
    s, w, n, e = CITIES[city]["bbox"]
    return s <= lat <= n and w <= lon <= e


def cache(name):
    return os.path.join(CACHE, name)


# ---------------------------------------------------------------- pull

def duckdb(sql):
    exe = os.environ.get("DUCKDB") or (cache("duckdb") if os.path.exists(cache("duckdb")) else shutil.which("duckdb"))
    if not exe:
        sys.exit("DuckDB CLI not found: put it at tools/places/.cache/duckdb or set DUCKDB (see README).")
    os.makedirs(cache("duckdb_tmp"), exist_ok=True)
    setup = (f"SET extension_directory='{cache('duckdb_ext')}'; SET temp_directory='{cache('duckdb_tmp')}'; "
             "SET memory_limit='1GB'; SET threads=2; SET enable_progress_bar=false;")
    subprocess.run([exe, "-c", setup + sql], check=True, env={**os.environ, "HOME": CACHE})


OVERTURE_COLUMNS = """id, names.primary AS name, confidence, basic_category, taxonomy.primary AS tax_primary,
  operating_status, brand.names.primary AS brand, [s.dataset FOR s IN sources] AS src,
  addresses[1].freeform AS addr, addresses[1].locality AS locality, addresses[1].postcode AS postcode,
  len(websites) AS n_web, len(socials) AS n_social, len(phones) AS n_phone,
  (bbox.xmin + bbox.xmax) / 2 AS lon, (bbox.ymin + bbox.ymax) / 2 AS lat"""

OVERTURE_FOOD = """(basic_category IN ('restaurant', 'casual_eatery', 'cafe', 'coffee_shop', 'fast_food_restaurant',
    'bar', 'brewery', 'non_alcoholic_beverage_venue', 'smoothie_juice_bar') OR tax_primary = 'patisserie_cake_shop')
  AND coalesce(tax_primary, '') NOT IN ('internet_cafe', 'cafeteria', 'hookah_bar')"""


def pull_overture(bboxes=None, parquet=None):
    """Every Overture place inside the city boxes (one pass over the release), then the food rows as CSV."""
    parquet = parquet or cache("overture_places.parquet")
    boxes = bboxes or [c["bbox"] for c in CITIES.values()]
    where = " OR ".join(f"(bbox.ymin > {s} AND bbox.ymax < {n} AND bbox.xmin > {w} AND bbox.xmax < {e})"
                        for s, w, n, e in boxes)
    if not os.path.exists(parquet):
        source = f"s3://overturemaps-us-west-2/release/{OVERTURE_RELEASE}/theme=places/type=place/*"
        duckdb(f"INSTALL httpfs; LOAD httpfs; SET s3_region='us-west-2'; COPY (SELECT {OVERTURE_COLUMNS} "
               f"FROM read_parquet('{source}', hive_partitioning=1) WHERE {where}) TO '{parquet}';")
    food = parquet.replace("_places.parquet", "_food.csv")
    duckdb(f"COPY (SELECT id, name, confidence, basic_category, tax_primary, operating_status, brand, "
           f"src[1] AS source, addr, coalesce(n_web, 0) + coalesce(n_social, 0) AS links, lat, lon "
           f"FROM '{parquet}' WHERE name IS NOT NULL AND {OVERTURE_FOOD} ORDER BY id) TO '{food}' (HEADER);")
    print("overture:", sum(1 for _ in open(food, encoding="utf-8")) - 1, "food rows ->", os.path.relpath(food))


def overpass(query, path):
    """One Overpass query, saved as JSON. Tries each server, waiting longer after each round."""
    if os.path.exists(path):
        return print("kept", os.path.relpath(path))
    body = urllib.parse.urlencode({"data": query}).encode()
    for attempt in range(4):
        for server in OVERPASS:
            try:
                request = urllib.request.Request(server, data=body, headers={"User-Agent": USER_AGENT})
                with urllib.request.urlopen(request, timeout=240) as response:
                    data = response.read()
                if not json.loads(data).get("elements"):   # a busy server answers 200 with remarks and no rows
                    raise ValueError("no elements")
                with open(path, "wb") as f:
                    f.write(data)
                return print("pulled", os.path.relpath(path), len(data), "bytes from", server)
            except Exception as error:   # timeouts, 429, 504, HTML error pages, empty answers
                print("  failed", server, type(error).__name__, str(error)[:80])
                time.sleep(10 * (attempt + 1))
    sys.exit(f"Overpass gave nothing for {path}; try again later.")


def pull_osm():
    for city, c in CITIES.items():
        area = f"area({c['area']})->.a;"
        overpass(f"""[out:json][timeout:180];{area}(
            nwr(area.a)["amenity"~"^(cafe|restaurant|fast_food|bar|pub|ice_cream|biergarten|food_court)$"];
            nwr(area.a)["shop"~"^(bakery|pastry|confectionery|coffee|tea|chocolate)$"];
            nwr(area.a)["craft"="brewery"];
            nwr(area.a)[~"^disused:(amenity|shop)$"~"^(cafe|restaurant|fast_food|bar|pub|ice_cream|bakery)$"];
            );out tags center meta;""", cache(f"osm_food_{city}.json"))
        overpass(f"""[out:json][timeout:120];{area}
            node(area.a)["place"~"^(suburb|quarter|neighbourhood)$"];out;""", cache(f"osm_hoods_{city}.json"))


# ---------------------------------------------------------------- load

OVERTURE_CATEGORY = {
    "bakery": "bakery", "patisserie_cake_shop": "bakery",
    "ice_cream_shop": "dessert", "dessert_shop": "dessert", "candy_store": "dessert", "chocolatier": "dessert",
    "cupcake_shop": "dessert", "donut_shop": "dessert", "indian_sweets_shop": "dessert",
    "frozen_yogurt_shop": "dessert", "smoothie_juice_bar": "dessert",
    "gastropub": "bar", "brewery": "brewery",
}
OVERTURE_BASIC = {"cafe": "cafe", "coffee_shop": "cafe", "non_alcoholic_beverage_venue": "cafe",
                  "bar": "bar", "brewery": "brewery", "smoothie_juice_bar": "dessert"}
OSM_RICH = ("website", "contact:website", "phone", "contact:phone", "opening_hours", "cuisine", "addr:street",
            "addr:housenumber", "contact:instagram", "contact:facebook", "start_date", "image", "wheelchair",
            "outdoor_seating", "internet_access", "diet:vegetarian", "takeaway", "delivery", "wikipedia", "level")


def latin(text):
    return bool(text) and bool(re.search(r"[A-Za-z]", text)) and not re.search(r"[^\u0000-\u024f\u2010-\u2027]", text)


def plain(name):
    """A name fit to be an alternative name: short, with no branch, address or company tacked on."""
    return len(name) <= 40 and not re.search(r"[,;:|/()\[\]]| - ", name)


def tidy(name):
    """One space between words, and a capital on every word typed in small letters ("Azzuri bay", "KABAB CORNER")."""
    words = name.split()
    if name.isupper() and len(name) > 5:
        words = [w.lower() for w in words]
    small = {"a", "an", "and", "at", "by", "de", "for", "in", "la", "n", "of", "on", "the", "to", "with"}
    return " ".join(w[:1].upper() + w[1:] if w.islower() and (i == 0 or w not in small) else w for i, w in enumerate(words))


def named(name, brands):
    """The tidy name and its editorial brand rule, if one matches. A rule also gives the outlet the brand's name."""
    name = tidy(name)
    padded = f" {norm(name)} "
    rule = next((b for b in brands if any(f" {norm(m)} " in padded for m in b["match"])), None)
    if rule and not rule.get("keepName"):
        name = rule["brand"]
    return name, rule


def load_overture(city, brands):
    rows = []
    with open(cache("overture_food.csv"), encoding="utf-8", newline="") as f:
        for r in csv.DictReader(f):
            lat, lon = float(r["lat"]), float(r["lon"])
            if not inside(city, lat, lon) or not latin(r["name"]) or r["operating_status"] not in ("", "open"):
                continue
            name, rule = named(r["name"], brands)
            rows.append({
                "gers": r["id"], "name": name, "norm": norm(name), "rule": rule, "lat": lat, "lon": lon,
                "conf": float(r["confidence"] or 0), "links": int(r["links"] or 0) > 0,
                "addr": r["addr"], "feeds": {r["source"]},
                "category": OVERTURE_CATEGORY.get(r["tax_primary"]) or OVERTURE_BASIC.get(r["basic_category"], "restaurant"),
            })
    return rows


def osm_category(t):
    amenity, shop = t.get("amenity"), t.get("shop")
    if t.get("craft") == "brewery" or t.get("microbrewery") == "yes":
        return "brewery"
    if amenity == "cafe" or shop in ("coffee", "tea"):
        return "cafe"
    if amenity in ("bar", "pub", "biergarten"):
        return "bar"
    if shop in ("bakery", "pastry"):
        return "bakery"
    if amenity == "ice_cream" or shop in ("confectionery", "chocolate"):
        return "dessert"
    return "restaurant" if amenity in ("restaurant", "fast_food", "food_court") else None


def load_osm(city, brands):
    """Live, named OSM food places, and separately the ones mapped as closed (`disused:`)."""
    with open(cache(f"osm_food_{city}.json"), encoding="utf-8") as f:
        data = json.load(f)
    pulled = data["osm3s"]["timestamp_osm_base"][:10]
    if pulled != OSM_DATE:
        sys.exit(f"{city}: the OSM pull in .cache/ is from {pulled}, but OSM_DATE says {OSM_DATE}. "
                 "Set OSM_DATE to the day of the pull (both cities must share it).")
    recent = str(int(OSM_DATE[:4]) - 3) + OSM_DATE[4:]
    live, closed = [], []
    for e in data["elements"]:
        t = e.get("tags", {})
        point = e if "lat" in e else e.get("center")
        name = t.get("name:en") if not latin(t.get("name")) else t["name"]
        if not point or not latin(name):
            continue
        name, rule = named(name, brands)
        row = {"osm": e["type"][0] + str(e["id"]), "name": name, "norm": norm(name), "rule": rule,
               "lat": point["lat"], "lon": point["lon"]}
        category = osm_category(t)
        if category is None or any(k.startswith("disused:") for k in t):
            closed.append(row)
            continue
        alt = [t.get(k) for k in ("name:en", "alt_name", "short_name")]
        row.update({
            "category": category, "alt": [a for a in alt if latin(a) and plain(a)],
            "wikidata": t.get("wikidata"), "brand": t.get("brand") if latin(t.get("brand")) else None,
            "brand_wd": "brand:wikidata" in t, "rich": sum(1 for k in OSM_RICH if k in t),
            "recent": e.get("timestamp", "") >= recent,
            "links": any(k in t for k in ("website", "contact:website", "contact:instagram", "contact:facebook")),
            "addr": " ".join(t[k] for k in ("addr:housenumber", "addr:street", "addr:suburb") if k in t),
        })
        live.append(row)
    return live, closed


def load_hoods(city, renamed):
    """OSM place nodes. `renamed` (editorial) maps a node id or a name to the name people use."""
    with open(cache(f"osm_hoods_{city}.json"), encoding="utf-8") as f:
        elements = json.load(f)["elements"]
    hoods = []
    for e in elements:
        t = e.get("tags", {})
        name = t.get("name:en") if latin(t.get("name:en")) else t.get("name")
        if e["type"] == "node" and latin(name) and inside(city, e["lat"], e["lon"]):
            name = renamed.get(f"n{e['id']}") or renamed.get(name) or " ".join(name.split())
            hoods.append({"name": name, "lat": e["lat"], "lon": e["lon"], "big": t.get("place") in ("suburb", "quarter")})
    return hoods


def hood_of(hoods, lat, lon):
    """The nearest suburb or quarter node if one is close, else the nearest place node of any kind."""
    def nearest(some):
        return min(((metres(lat, lon, h["lat"], h["lon"]), h["name"]) for h in some), default=(math.inf, None))
    big = nearest(h for h in hoods if h["big"])
    return big[1] if big[0] <= HOOD_PREFER_M else nearest(hoods)[1]


# ---------------------------------------------------------------- collapse, match, score

def collapse(rows, quality):
    """One row per normalised name within DUPLICATE_M: the best stays and takes the others' link flag and feeds."""
    kept, grid = [], Grid()
    for r in sorted(rows, key=quality, reverse=True):
        twin = next((k for d, k in grid.near(r["lat"], r["lon"], DUPLICATE_M) if k["norm"] == r["norm"]), None)
        if twin:
            twin["links"] = twin["links"] or r["links"]
            twin.get("feeds", set()).update(r.get("feeds", ()))
        else:
            kept.append(r)
            grid.add(r)
    return kept


def match(overture, osm):
    """Pairs each OSM element with at most one Overture row: similar name within MATCH_M, closest first."""
    grid = Grid(overture)
    pairs = []
    for o in osm:
        for d, v in grid.near(o["lat"], o["lon"], MATCH_M):
            if similar(o["norm"], v["norm"]):
                pairs.append((o["norm"] != v["norm"], d, o["osm"], v["gers"], o, v))
    taken, places = set(), []
    for _, d, _, _, o, v in sorted(pairs, key=lambda p: p[:4]):
        if o["osm"] in taken or v["gers"] in taken:
            continue
        taken.update((o["osm"], v["gers"]))
        alt = o["alt"] + ([v["name"]] if v["norm"] != o["norm"] and plain(v["name"]) else [])
        places.append({**v, **o, "alt": alt, "overture_name": v["name"], "rule": o["rule"] or v["rule"], "links": o["links"] or v["links"],
                       "addr": v["addr"] or o["addr"], "offset": round(d), "overture_at": (v["lat"], v["lon"]),
                       "category": "brewery" if "brewery" in (o["category"], v["category"]) else o["category"]})
    places += [{**o, "gers": None, "conf": 0.0, "offset": None} for o in osm if o["osm"] not in taken]
    places += [{**v, "osm": None, "alt": [], "wikidata": None, "brand": None, "brand_wd": False, "rich": 0,
                "recent": False, "offset": None} for v in overture if v["gers"] not in taken]
    return places


def score(p):
    """How sure we are that the place exists, is where the pin says, and is worth a pin."""
    points = 30 if p["osm"] and p["gers"] else 0     # both sources agree on name and spot
    points += round(20 * p["conf"])                   # Overture confidence, 0 to 20
    points += 5 if p["links"] else 0                  # has a website or a social page
    points += min(p["rich"], 10)                      # how carefully it is mapped in OSM
    points += 5 if p["recent"] else 0                 # OSM element touched in the last three years
    points += 15 if p["wikidata"] else 0              # has its own Wikidata item
    points += 3 if p["brand_wd"] else 0               # its brand has one
    return points


def mark_chains(places):
    """Sets `brand`, `chain` and `skip`. A chain is an editorial brand rule, an OSM brand tag backed by Wikidata
    or by a second outlet, or a name seen at CHAIN_MIN spots in the city."""
    spots = collections.Counter(p["norm"] for p in places)
    for p in places:
        rule = p["rule"]
        p["skip"] = bool(rule and rule.get("skip"))
        if rule:
            p["brand"], p["chain"] = rule["brand"], rule.get("chain", True)
            p["category"] = rule.get("category", p["category"])
            p["alt"] = list(rule.get("altNames", []))
        elif p["brand"] and (p["brand_wd"] or spots[p["norm"]] >= 2):
            p["chain"] = True
        elif spots[p["norm"]] >= CHAIN_MIN:
            p["brand"], p["chain"] = p["name"], True
        else:
            p["brand"], p["chain"] = None, False


def candidates(city, rules):
    """Every place of the city from both sources, matched, scored and named by area. Best first."""
    brands, renamed = rules.get("brands", []), rules.get(city, {}).get("neighbourhoods", {})
    overture = collapse(load_overture(city, brands), lambda r: r["conf"])
    live, closed = load_osm(city, brands)
    osm = collapse(live, lambda r: (r["rich"], r["recent"]))
    shut = Grid(closed)
    places = match(overture, osm)
    hoods = load_hoods(city, renamed)
    for p in places:
        p["score"] = score(p)
        p["hood"] = hood_of(hoods, p["lat"], p["lon"])
        p["shut"] = any(similar(p["norm"], c["norm"]) for _, c in shut.near(p["lat"], p["lon"], MATCH_M))
    mark_chains(places)
    places.sort(key=lambda p: (-p["score"], p["name"], p["osm"] or p["gers"]))
    print(f"{city}: overture {len(overture)}, osm {len(osm)} live and {len(closed)} closed, "
          f"in both {sum(1 for p in places if p['osm'] and p['gers'])}")
    return places


# ---------------------------------------------------------------- pick

def chain_key(p):
    return norm(p["brand"]) if p["chain"] else None


def pick(city, places):
    """Best first: in both sources and in agreement, with a cap per chain, per neighbourhood and per category."""
    target = AUTO_TARGET[city]
    chosen, per_chain, per_hood, per_category = [], collections.Counter(), collections.Counter(), collections.Counter()
    for p in places:
        if len(chosen) >= target:
            break
        if p["offset"] is None or p["offset"] > AGREE_M or p["conf"] < MIN_CONFIDENCE or p["shut"] or p["skip"]:
            continue
        key = chain_key(p)
        if (key and per_chain[key] >= CHAIN_CAP) or per_hood[p["hood"]] >= HOOD_CAP:
            continue
        if per_category[p["category"]] >= CATEGORY_SHARE.get(p["category"], 1) * target:
            continue
        chosen.append(p)
        per_chain[key] += 1
        per_hood[p["hood"]] += 1
        per_category[p["category"]] += 1
    return chosen


# ---------------------------------------------------------------- editorial

def find(places, rule, what):
    """The rows an editorial rule points at: by `osm` or `gers` ref (one or a list), else by name and neighbourhood.
    A rule with a ref and a name must agree with the data, so a mistyped ref cannot hit another place."""
    refs = {r for key in ("osm", "gers") for r in ([rule[key]] if isinstance(rule.get(key), str) else rule.get(key, []))}
    wanted = norm(rule["name"]) if rule.get("name") else None
    if refs:
        hits = [p for p in places if p["osm"] in refs or p["gers"] in refs]
        if len(hits) != len(refs) or any(wanted and not similar(wanted, p["norm"]) for p in hits):
            sys.exit(f"editorial.json: {what} {json.dumps(rule, ensure_ascii=False)} does not match the data")
    else:
        hits = [p for p in places if p["norm"] == wanted and rule.get("neighbourhood") in (None, p["hood"])]
        if not hits:
            sys.exit(f"editorial.json: no row for {what} {json.dumps(rule, ensure_ascii=False)}")
    return hits


def editorial(city, chosen, places, rules):
    """Applied last: drop, then force in, then fix names, then make sure the chain cap still holds."""
    dropped = set()
    for rule in rules.get("drop", []):
        dropped.update(id(p) for p in find(places, rule, "drop"))
    chosen = [p for p in chosen if id(p) not in dropped]

    for rule in rules.get("add", []):
        hits = [p for p in find(places, rule, "add") if id(p) not in dropped]
        if len(hits) != 1:   # ambiguous or dropped: the editor must point at one row with "osm" or "gers"
            sys.exit(f"editorial.json: add {rule['name']!r} in {rule.get('neighbourhood')!r} matches {len(hits)} rows")
        p = hits[0]
        p["curated"] = True
        if p not in chosen:
            chosen.append(p)

    for rule in rules.get("fix", []):
        for p in find(places, rule, "fix"):
            if rule.get("to"):
                if norm(rule["to"]) != p["norm"] and p["name"] not in p["alt"]:
                    p["alt"] = [p["name"]] + p["alt"]
                p["brand"] = rule["to"] if p["brand"] == p["name"] else p["brand"]
                p["name"], p["norm"] = rule["to"], norm(rule["to"])
            p["category"] = rule.get("category", p["category"])
            p["alt"] = rule.get("altNames", p["alt"])
            p["hood"] = rule.get("area", p["hood"])
            if "brand" in rule:
                p["brand"], p["chain"] = rule["brand"], rule.get("chain", bool(rule["brand"]))

    # Chain cap again, forced places first, then one place per name within DUPLICATE_M.
    chosen.sort(key=lambda p: (not p.get("curated"), -p["score"], p["name"]))
    final, per_chain, grid = [], collections.Counter(), Grid()
    for p in chosen:
        key = chain_key(p)
        if key and per_chain[key] >= CHAIN_CAP:
            continue
        if any(similar(p["norm"], k["norm"]) for _, k in grid.near(p["lat"], p["lon"], DUPLICATE_M)):
            continue
        per_chain[key] += 1
        grid.add(p)
        final.append(p)
    return final


# ---------------------------------------------------------------- emit

def assign_ids(city, final, registry):
    """Ids are minted once per place and never reused. ids.json maps each source ref to its id."""
    book = registry.setdefault(city, {"next": 1, "refs": {}})
    used = set()
    for p in final:
        keys = [k for k in ("osm:" + p["osm"] if p["osm"] else None, "gers:" + p["gers"] if p["gers"] else None) if k]
        known = next((book["refs"][k] for k in keys if book["refs"].get(k) and book["refs"][k] not in used), None)
        if not known:
            known = f"{CITIES[city]['prefix']}_{book['next']:04d}"
            book["next"] += 1
        used.add(known)
        p["id"] = known
        for k in keys:
            book["refs"].setdefault(k, known)


def record(p):
    alt = []
    for a in p["alt"]:
        if norm(a) != p["norm"] and a not in alt:
            alt.append(a)
    return {
        "id": p["id"], "name": p["name"], "altNames": alt, "category": p["category"],
        "lat": round(p["lat"], 6), "lon": round(p["lon"], 6), "neighbourhood": p["hood"],
        "brand": p["brand"], "chain": p["chain"],
        "refs": {"gers": p["gers"], "osm": p["osm"], "wikidata": p["wikidata"]},
        "score": p["score"], "curated": bool(p.get("curated")), "verifiedOn": None,
    }


def write(city, final):
    head = {"schema": 1, "city": city, "generated": GENERATED,
            "sources": {"overture": OVERTURE_RELEASE, "osm": OSM_DATE}, "license": "ODbL-1.0"}
    rows = [json.dumps(record(p), ensure_ascii=False, separators=(",", ":")) for p in sorted(final, key=lambda p: p["id"])]
    text = json.dumps(head, separators=(",", ":"))[:-1] + ',"places":[\n' + ",\n".join(rows) + "\n]}\n"
    path = os.path.join(OUT, f"places-{city}.json")
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    print(f"{city}: {len(final)} places, {len(text.encode()) // 1024} KB -> {os.path.relpath(path)}")


def review_sheet(city, places, final):
    """A table in .cache/ for the hand pass: every candidate, with both coordinates and how far apart they are."""
    picked = {id(p) for p in final}
    with open(cache(f"review-{city}.tsv"), "w", encoding="utf-8", newline="") as f:
        sheet = csv.writer(f, delimiter="\t", quoting=csv.QUOTE_NONE, quotechar=None, escapechar="\\")
        sheet.writerow(("picked", "score", "name", "category", "hood", "chain", "conf", "offset_m", "osm", "lat", "lon",
                        "overture_lat", "overture_lon", "gers", "overture_name", "address"))
        for p in places:
            sheet.writerow((
                "yes" if id(p) in picked else "", p["score"], p["name"], p["category"], p["hood"],
                p["brand"] if p["chain"] else "", round(p["conf"], 2), "" if p["offset"] is None else p["offset"],
                p["osm"] or "", round(p["lat"], 6), round(p["lon"], 6), *(p.get("overture_at") or ("", "")),
                p["gers"] or "", p.get("overture_name", ""), " ".join((p["addr"] or "").split())))


def build():
    with open(os.path.join(HERE, "editorial.json"), encoding="utf-8") as f:
        rules = json.load(f)
    ids_path = os.path.join(HERE, "ids.json")
    registry = json.load(open(ids_path, encoding="utf-8")) if os.path.exists(ids_path) else {}
    os.makedirs(OUT, exist_ok=True)
    for city in CITIES:
        places = candidates(city, rules)
        final = editorial(city, pick(city, places), places, rules.get(city, {}))
        assign_ids(city, final, registry)
        write(city, final)
        review_sheet(city, places, final)
    with open(ids_path, "w", encoding="utf-8") as f:
        json.dump(registry, f, indent=0, sort_keys=True)
        f.write("\n")


def show(city, texts):
    """Prints every row of both sources whose name contains one of the texts, for writing editorial rules."""
    with open(os.path.join(HERE, "editorial.json"), encoding="utf-8") as f:
        places = candidates(city, json.load(f))
    for text in texts:
        print("##", text)
        for p in places:
            if norm(text) not in p["norm"] and not any(norm(text) in norm(a) for a in p["alt"]):
                continue
            both = f"both {p['offset']} m apart" if p["offset"] is not None else ("osm only" if p["osm"] else "overture only")
            both += " (" + "+".join(sorted(p["feeds"])) + ")" if p["gers"] else ""
            print(f"{p['score']:3} {p['name']} | {p['category']} | {p['hood']} | {both} | conf {p['conf']:.2f} | "
                  f"{p['lat']:.5f},{p['lon']:.5f} | osm {p['osm']} | gers {p['gers']} | {p['addr']}"
                  + (f" | overture name {p['overture_name']}" if p.get("overture_name", p["name"]) != p["name"] else "")
                  + (" | CLOSED in OSM nearby" if p["shut"] else ""))


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "pull":
        os.makedirs(CACHE, exist_ok=True)
        pull_osm()
        pull_overture()
    elif command == "build":
        build()
    elif command == "find" and len(sys.argv) > 3 and sys.argv[2] in CITIES:
        show(sys.argv[2], sys.argv[3:])
    else:
        sys.exit(__doc__)
