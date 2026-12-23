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

The app's versions are pinned in
[`Package.resolved`](Daijin/Daijin.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved).
The full notices ship in the app at Settings → Acknowledgements:
[`GRDB-LICENSE.txt`](Daijin/Resources/GRDB-LICENSE.txt),
[`APACHE-2.0-LICENSE.txt`](Daijin/Resources/APACHE-2.0-LICENSE.txt) and
[`LOGGER-LICENSE.txt`](Daijin/Resources/LOGGER-LICENSE.txt). None of the Google
packages has a separate NOTICE file.

No code, regular expressions, fixtures or artwork come from the checkouts in
`.research-repos/`. The cat is an original character made for Daijin with
OpenAI image generation (through Codex) and cleaned up locally. The app icon is
cut from it. Originals are in [`Daijin/Artwork/`](Daijin/Artwork).
