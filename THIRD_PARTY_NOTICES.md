# Third-party inventory

| Dependency | Version | Source | Licence | Modified | Used by |
| --- | --- | --- | --- | --- | --- |
| GRDB.swift | 7.12.1 (pinned in `Package.resolved`) | https://github.com/groue/GRDB.swift | MIT | No | `DaijinCore` (SQLite storage) |
| GoogleSignIn-iOS | 9.2.0 | https://github.com/google/GoogleSignIn-iOS | Apache-2.0 | No | Daijin app (connect Gmail) |
| AppAuth-iOS | 2.1.0 | https://github.com/openid/AppAuth-iOS | Apache-2.0 | No | GoogleSignIn |
| GTMAppAuth | 5.0.0 | https://github.com/google/GTMAppAuth | Apache-2.0 | No | GoogleSignIn (Keychain storage) |
| gtm-session-fetcher | 3.5.0 | https://github.com/google/gtm-session-fetcher | Apache-2.0 | No | GoogleSignIn |
| app-check | 11.3.2 | https://github.com/google/app-check | Apache-2.0 | No | GoogleSignIn (not switched on) |
| GoogleUtilities | 8.1.6 | https://github.com/google/GoogleUtilities | Apache-2.0 and MIT (c) 2017 Landon J. Fuller | No | GoogleSignIn |
| interop-ios-for-google-sdks | 101.0.0 | https://github.com/google/interop-ios-for-google-sdks | Apache-2.0 | No | app-check |
| promises | 2.4.1 | https://github.com/google/promises | Apache-2.0 | No | GoogleSignIn |
| supabase-swift | 2.56.0 | https://github.com/supabase/supabase-swift | MIT (c) 2021 Supabase | No | Daijin app (the places server: `Auth`, `PostgREST`, `Storage`, `Functions` only; not `Realtime`) |
| swift-concurrency-extras | 1.4.3 | https://github.com/pointfreeco/swift-concurrency-extras | MIT (c) 2023 Point-Free | No | supabase-swift |
| swift-clocks | 1.1.2 | https://github.com/pointfreeco/swift-clocks | MIT (c) 2022 Point-Free | No | supabase-swift |
| xctest-dynamic-overlay | 1.13.1 | https://github.com/pointfreeco/xctest-dynamic-overlay | MIT (c) 2021 Point-Free, Inc. | No | supabase-swift (through swift-clocks) |
| swift-issue-reporting | 2.1.2 | https://github.com/pointfreeco/swift-issue-reporting | MIT (c) 2021 Point-Free, Inc. | No | supabase-swift (through swift-clocks) |
| swift-http-types | 1.9.0 | https://github.com/apple/swift-http-types | Apache-2.0, with NOTICE | No | supabase-swift |
| swift-crypto | 5.4.0 | https://github.com/apple/swift-crypto | Apache-2.0, with NOTICE | No | supabase-swift |
| swift-asn1 | 1.8.1 | https://github.com/apple/swift-asn1 | Apache-2.0, with NOTICE | No | swift-crypto (resolved, but not built into the app: on Apple platforms `Crypto` is CryptoKit) |

The app's versions are pinned in
[`Package.resolved`](Daijin/Daijin.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved).
The full notices ship in the app at Settings → Acknowledgements:
[`GRDB-LICENSE.txt`](Daijin/Resources/GRDB-LICENSE.txt),
[`APACHE-2.0-LICENSE.txt`](Daijin/Resources/APACHE-2.0-LICENSE.txt) and
[`LOGGER-LICENSE.txt`](Daijin/Resources/LOGGER-LICENSE.txt). None of the Google
packages has a separate NOTICE file.

For the places server the app also ships
[`SUPABASE-LICENSE.txt`](Daijin/Resources/SUPABASE-LICENSE.txt),
[`POINTFREE-LICENSE.txt`](Daijin/Resources/POINTFREE-LICENSE.txt) (one MIT text
for the four Point-Free packages, each with its own copyright line) and
[`SWIFT-PACKAGES-NOTICE.txt`](Daijin/Resources/SWIFT-PACKAGES-NOTICE.txt), the
NOTICE files of swift-http-types, swift-crypto and swift-asn1 word for word.
Their licence is the Apache-2.0 text already shipped. Each licence was read in
the checkout the build resolves, at the versions above. The three files are in
the app bundle; the Acknowledgements screen does not list them yet.

## Starter places data

The places the map starts with, [`places-chennai.json`](Daijin/Resources/Places/places-chennai.json) and
[`places-bengaluru.json`](Daijin/Resources/Places/places-bengaluru.json), are data, not code, and carry their
own licence: the Open Database License (ODbL) 1.0, https://opendatacommons.org/licenses/odbl/1-0/. The
code's licence does not cover them.

| Source | Version | Licence | Modified | Used for |
| --- | --- | --- | --- | --- |
| OpenStreetMap, © OpenStreetMap contributors, https://www.openstreetmap.org/copyright | Overpass pull of 2026-12-24 | ODbL 1.0 | Yes | Names, positions, categories, neighbourhoods |
| Overture Maps Foundation, overturemaps.org, Places theme | 2026-12-16.0 | CDLA-Permissive-2.0 (Meta, Microsoft rows); Apache-2.0 (Foursquare rows, Copyright 2024 Foursquare Labs, Inc.) | Yes | GERS ids, a second opinion on each position |

Modified means filtered to food and drink in two cities, matched, merged, scored and edited by hand
([`tools/places/`](tools/places/README.md)). The full notices, with Foursquare's and the line saying what
changed, ship beside the data: [`PLACES-LICENSE.txt`](Daijin/Resources/Places/PLACES-LICENSE.txt) and
[`PLACES-NOTICE.txt`](Daijin/Resources/Places/PLACES-NOTICE.txt). No place comes from Apple, Google, Zomato, Swiggy or Instagram,
and nothing was scraped.

## Sample photos

The fourteen pictures in the sample journal (`Daijin/Resources/SamplePhotos/`) are from Wikimedia Commons under
CC0 1.0, cropped and resized. Each file's page and author:
[`SAMPLE-PHOTOS-SOURCES.md`](Daijin/Resources/SamplePhotos/SAMPLE-PHOTOS-SOURCES.md). The app lists them under
Settings > Acknowledgements.

## Research checkouts and artwork

No code, regular expressions, fixtures or artwork come from the checkouts in
`.research-repos/`. The cat is an original character made for Daijin with
OpenAI image generation (through Codex) and cleaned up locally. The app icon is
cut from it. Originals are in [`Daijin/Artwork/`](Daijin/Artwork).
