#!/usr/bin/env python3
"""Checks the two starter-place files in Daijin/Resources/Places and prints what is in them.

    python3 tools/places/check.py

Shares no code with build.py on purpose, so a slip there is not repeated here. Exits 1 if anything is wrong.
"""
import collections
import json
import math
import os
import re
import sys
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
PLACES = os.path.join(HERE, "..", "..", "Daijin", "Resources", "Places")
CITIES = {  # prefix, then south, west, north, east
    "chennai": ("che", 12.80, 80.10, 13.24, 80.35),
    "bengaluru": ("blr", 12.80, 77.40, 13.24, 77.80),
}
CATEGORIES = {"cafe", "restaurant", "bakery", "dessert", "bar", "brewery"}
PLACE_KEYS = ["id", "name", "altNames", "category", "lat", "lon", "neighbourhood", "brand", "chain", "refs",
              "score", "curated", "verifiedOn"]
DUPLICATE_M = 150
CHAIN_CAP = 3
MAX_BYTES = 150_000
STOP = {"the", "restaurant", "restaurants", "hotel", "and", "pure", "veg", "vegetarian", "family",
        "sri", "shri", "shree", "sree", "new", "pvt", "ltd"}
DAY = re.compile(r"^\d{4}-\d{2}-\d{2}$")


def norm(name):
    """The same normalisation as build.py: lowercase, no accents or punctuation, without filler words."""
    s = unicodedata.normalize("NFKD", name.lower())
    s = "".join(c for c in s if not unicodedata.combining(c))
    s = s.replace("&", " and ").replace("'", "").replace("\u2019", "")
    words = re.sub(r"[^a-z0-9]+", " ", s).split()
    return " ".join(w for w in words if w not in STOP) or " ".join(words)


def metres(a, b):
    return math.hypot((a["lat"] - b["lat"]) * 111_320,
                      (a["lon"] - b["lon"]) * 111_320 * math.cos(math.radians(a["lat"])))


def decimals(number):
    return len(repr(number).partition(".")[2])


def check(city, registry):
    prefix, south, west, north, east = CITIES[city]
    path = os.path.join(PLACES, f"places-{city}.json")
    with open(path, encoding="utf-8") as f:
        text = f.read()
    data = json.loads(text)
    wrong = []

    def need(ok, message):
        if not ok:
            wrong.append(message)

    need(list(data) == ["schema", "city", "generated", "sources", "license", "places"], "top-level keys")
    need(data.get("schema") == 1 and data.get("city") == city and data.get("license") == "ODbL-1.0", "schema, city or license")
    sources = data.get("sources", {})
    need(list(sources) == ["overture", "osm"] and isinstance(sources.get("overture"), str), "sources keys")
    need(bool(DAY.match(str(data.get("generated")))) and bool(DAY.match(str(sources.get("osm")))), "dates")
    need(len(text.encode()) <= MAX_BYTES, f"file is {len(text.encode())} bytes, over {MAX_BYTES}")

    places = data["places"]
    ids = [p.get("id") for p in places]
    need(len(set(ids)) == len(ids), "ids are not unique")
    need(ids == sorted(ids), "places are not sorted by id")
    book = registry.get(city, {"next": 1, "refs": {}})
    seen_refs = collections.Counter()
    for p in places:
        tag = f"{p.get('id')} {p.get('name')!r}"
        need(list(p) == PLACE_KEYS, f"{tag}: keys {list(p)}")
        if list(p) != PLACE_KEYS:
            continue
        need(bool(re.fullmatch(prefix + r"_\d{4}", str(p["id"]))), f"{tag}: id")
        need(isinstance(p["name"], str) and p["name"].strip() == p["name"] != "", f"{tag}: name")
        need(isinstance(p["altNames"], list) and all(isinstance(a, str) and a for a in p["altNames"]), f"{tag}: altNames")
        need(p["category"] in CATEGORIES, f"{tag}: category {p['category']!r}")
        need(type(p["lat"]) is float and type(p["lon"]) is float, f"{tag}: lat/lon are not numbers with a fraction")
        need(south <= p["lat"] <= north and west <= p["lon"] <= east, f"{tag}: outside the {city} box")
        need(decimals(p["lat"]) <= 6 and decimals(p["lon"]) <= 6, f"{tag}: more than 6 decimals")
        need(isinstance(p["neighbourhood"], str) and p["neighbourhood"] != "", f"{tag}: neighbourhood")
        need(type(p["chain"]) is bool and type(p["curated"]) is bool, f"{tag}: chain/curated")
        need(isinstance(p["brand"], str) and p["brand"] != "" if p["chain"] else p["brand"] is None, f"{tag}: brand and chain disagree")
        need(type(p["score"]) is int and p["score"] >= 0, f"{tag}: score")
        need(p["verifiedOn"] is None, f"{tag}: verifiedOn")
        refs = p["refs"]
        need(isinstance(refs, dict) and list(refs) == ["gers", "osm", "wikidata"], f"{tag}: refs keys")
        need(refs.get("osm") is None or bool(re.fullmatch(r"[nwr]\d+", refs["osm"])), f"{tag}: osm ref")
        need(refs.get("gers") is None or bool(re.fullmatch(r"[0-9a-f-]{32,36}", refs["gers"])), f"{tag}: gers ref")
        need(refs.get("wikidata") is None or bool(re.fullmatch(r"Q\d+", refs["wikidata"])), f"{tag}: wikidata ref")
        need(bool(refs.get("osm") or refs.get("gers")), f"{tag}: no source ref")
        for kind in ("osm", "gers"):
            if refs.get(kind):
                seen_refs[kind + ":" + refs[kind]] += 1
                need(book["refs"].get(kind + ":" + refs[kind]) == p["id"], f"{tag}: ids.json does not map {kind} ref to this id")
    need(all(n == 1 for n in seen_refs.values()), "two places share a source ref")
    need(all(int(i[4:]) < book["next"] for i in ids if isinstance(i, str) and i[4:].isdigit()), "ids.json `next` is behind")
    need(set(ids) <= set(book["refs"].values()), "an id is missing from ids.json")

    # No two places with the same normalised name within DUPLICATE_M.
    by_name = collections.defaultdict(list)
    for p in places:
        by_name[norm(p["name"])].append(p)
    for name, same in by_name.items():
        for i, a in enumerate(same):
            for b in same[i + 1:]:
                need(metres(a, b) > DUPLICATE_M, f"{a['id']} and {b['id']} are both {name!r}, {metres(a, b):.0f} m apart")
        need(len(same) <= CHAIN_CAP, f"{len(same)} places are named {name!r}; the cap is {CHAIN_CAP}")

    # Chain cap, by brand.
    brands = collections.Counter(norm(p["brand"]) for p in places if p.get("chain") and p.get("brand"))
    for brand, n in brands.items():
        need(n <= CHAIN_CAP, f"{n} outlets of {brand!r}; the cap is {CHAIN_CAP}")

    categories = collections.Counter(p["category"] for p in places)
    hoods = collections.Counter(p["neighbourhood"] for p in places)
    print(f"\n{city}: {len(places)} places, {len(text.encode()) / 1000:.0f} KB, generated {data.get('generated')}, "
          f"Overture {sources.get('overture')}, OSM {sources.get('osm')}")
    print("  category:", ", ".join(f"{c} {categories[c]}" for c in sorted(CATEGORIES, key=lambda c: -categories[c])))
    print(f"  curated {sum(p['curated'] for p in places)}, chain outlets {sum(p['chain'] for p in places)} "
          f"of {len(brands)} brands, in both sources {sum(1 for p in places if p['refs']['osm'] and p['refs']['gers'])}, "
          f"with Wikidata {sum(1 for p in places if p['refs']['wikidata'])}")
    print(f"  neighbourhoods: {len(hoods)}; the largest holds {max(hoods.values())} places")
    print("  " + ", ".join(f"{h} {n}" for h, n in sorted(hoods.items(), key=lambda x: (-x[1], x[0]))))
    for message in wrong:
        print("  WRONG:", message)
    return len(wrong)


if __name__ == "__main__":
    with open(os.path.join(HERE, "ids.json"), encoding="utf-8") as f:
        ids = json.load(f)
    failures = sum(check(city, ids) for city in CITIES)
    print(f"\n{'OK: every check passed' if not failures else f'{failures} check(s) failed'}")
    sys.exit(1 if failures else 0)
