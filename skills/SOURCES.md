# Installed Agent Skills for Daijin

All skills live canonically in `skills/<name>/` and are symlinked into `.claude/skills/<name>` (Claude Code) and `.agents/skills/<name>` (Codex / Open Agent Skills) so every agent loads each skill once without duplication.

Selection follows Anthropic's Claude 5 / Opus 5.6 context engineering guidance: **minimal overlap, progressive disclosure (`references/` loaded on demand), and MIT-only licensing** compatible with App Store release.

| Skill | Focus | Upstream Repository | Pinned Commit | License |
| --- | --- | --- | --- | --- |
| [`swiftui-pro`](swiftui-pro/SKILL.md) | Modern SwiftUI APIs, `@Observable`, performance, accessibility, resizability, Swift 6.4+ hygiene | [twostraws/SwiftUI-Agent-Skill](https://github.com/twostraws/SwiftUI-Agent-Skill) | `f2920b63995263f57b3e198674e89a602efba6d2` | MIT |
| [`swiftui-ui-patterns`](swiftui-ui-patterns/SKILL.md) | iOS 18+ SwiftUI screen & navigation architecture (`TabView`, `NavigationStack`, `.sheet(item:)`, forms, lists, haptics) | [Dimillian/Skills](https://github.com/Dimillian/Skills) | `05ba982bfeb0d77d3c97d4542b0ee15034d05f84` | MIT |
| [`ios-design-guidelines`](ios-design-guidelines/SKILL.md) | Apple Human Interface Guidelines for iPhone (44pt touch targets, thumb zone, 8pt grid, Dynamic Type, Dark Mode, SF Symbols, permissions) | [ehmo/platform-design-skills](https://github.com/ehmo/platform-design-skills) (`skills/ios`) | `571fd52e2d9705253a73b8f919a424ff95ad5bbe` | MIT |
| [`swiftui-liquid-glass`](swiftui-liquid-glass/SKILL.md) | iOS 26+ Liquid Glass progressive enhancement with mandatory `#available(iOS 26, *)` fallbacks for iOS 18+ | [Dimillian/Skills](https://github.com/Dimillian/Skills) | `05ba982bfeb0d77d3c97d4542b0ee15034d05f84` | MIT |
| [`app-intents`](app-intents/SKILL.md) | App Intents for Apple Pay Wallet, SMS, and Mail Shortcuts automations, Widgets, and `AppIntentsTesting` | [n0an/App-Intents-Agent-Skill](https://github.com/n0an/App-Intents-Agent-Skill) | `28542b9668390a09fea33c33edadd88d7e68f1d8` | MIT |
| [`swift-concurrency`](swift-concurrency/SKILL.md) | Swift 6 strict concurrency (`@MainActor`, actors, `Sendable`, async/await for Gmail sync & GRDB) | [AvdLee/Swift-Concurrency-Agent-Skill](https://github.com/AvdLee/Swift-Concurrency-Agent-Skill) | `73194a07a3f1ae43bcd0a2c985a9c49c0a8d371f` | MIT |
| [`swift-testing`](swift-testing/SKILL.md) | Modern Swift Testing (`@Test`, `#expect`, parameterized tests, parallel isolation) | [AvdLee/Swift-Testing-Agent-Skill](https://github.com/AvdLee/Swift-Testing-Agent-Skill) | `798e9b1a2bcac164d4f0c781908199e754f0bab6` | MIT |

## Why these seven (and not a 50-skill bundle)

- **Zero redundant SwiftUI skill clash**: `swiftui-pro` owns API standards and code review, `swiftui-ui-patterns` owns concrete screen/navigation composition, `ios-design-guidelines` owns Apple HIG visual/interaction rules, and `swiftui-liquid-glass` owns iOS 26+ progressive glass adoption with iOS 18 fallbacks.
- **Direct fit to Daijin's stack**: `app-intents` covers Wallet/SMS/Mail Shortcuts capture; `swift-concurrency` covers Swift 6 safety for Gmail sync and SQLite/GRDB; `swift-testing` covers deterministic ledger and parser tests.
- **Clean upstream attribution**: Each skill folder preserves its upstream `LICENSE` file.
