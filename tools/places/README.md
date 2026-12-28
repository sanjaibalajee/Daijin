# Starter places

Builds the places the map shows before the owner has added any: `Daijin/Resources/Places/places-chennai.json`
and `places-bengaluru.json`. The only sources are Overture Maps Places and OpenStreetMap. Never add Apple,
Google, Zomato, Swiggy or Instagram as a source, and never scrape.

```sh
python3 tools/places/build.py pull     # download into .cache/ (git-ignored); keeps what is already there
python3 tools/places/build.py build    # match, score, pick, apply editorial.json, write both JSON files
python3 tools/places/check.py          # must end with "OK: every check passed"
python3 tools/places/build.py find chennai amethyst "ratna cafe"   # every row of both sources for a name
```

Needs Python 3 (standard library only) and the DuckDB CLI at `.cache/duckdb`, on the PATH, or named by `DUCKDB`.
DuckDB is held to 1 GB and 2 threads. The first `pull` reads Overture from S3, then asks Overpass for each city.

What `build` does, in order:
1. Collapse duplicates in each source: same normalised name within 150 m.
2. Match Overture to OpenStreetMap: similar name within 200 m, one to one. Name and pin come from OpenStreetMap.
3. Score: in both sources, Overture confidence, a website or social link, OSM tag richness, a recent edit, Wikidata.
4. Pick only places in both sources whose pins agree within 60 m, best score first, at most 3 outlets of a chain
   and 12 places per neighbourhood. The neighbourhood is the nearest OSM place node.
5. Apply `editorial.json` last: `brands` (one name per chain, or `skip`), then each city's `drop`, `add`, `fix`.
   A rule names a row by `osm` or `gers` ref and gives a reason, never a coordinate; a stale rule fails the build.
6. Give ids from `ids.json`: minted once per source ref, never reused. Commit it with the output; never edit it.

To refresh: set `OVERTURE_RELEASE` in `build.py`, delete `.cache/overture_*` and `.cache/osm_*`, run `pull`, set
`OSM_DATE` to that day and `GENERATED` to today, then `build`, `check.py`, and read the JSON diff before committing.

The output is under ODbL 1.0, not the code's licence: keep `PLACES-LICENSE.txt` and `PLACES-NOTICE.txt` next to it in `Daijin/Resources/Places/`.
