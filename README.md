<img src="assets/icon.svg" width="64" height="64" alt="">

# Daijin (`expense27`)

A privacy-first iPhone spending tracker for Indian credit cards, Apple Pay, UPI, and debit cards—named after **Daijin**, the mischievous little white cat from Makoto Shinkai's *Suzume* (and a playful Japanese pun on *大尽* / *大臣*, "big spender" and "treasurer").

## Workspace layout

- [`Daijin/`](Daijin/README.md) — Native SwiftUI iPhone app folders (iOS 18.0+, progressive iOS 26+ Liquid Glass)
- [`Packages/DaijinCore/`](Packages/DaijinCore/Package.swift) — Pure Swift 6 domain package (`swift test --package-path Packages/DaijinCore`)
- [`skills/`](skills/SOURCES.md) — Curated MIT-licensed iOS, SwiftUI, Apple HIG, App Intents, Concurrency, and Testing skills (linked into `.claude/skills/` and `.agents/skills/`)
- [`AGENTS.md`](AGENTS.md) & [`CLAUDE.md`](CLAUDE.md) — Lean cross-agent and Claude Opus 5.6 project configuration
- [`.claude/`](.claude/settings.json) — Deterministic permissions, Opus 5.6 effort settings, path-scoped rules, Stop hook, and read-only spec reviewer

## Planning & research

- [Build plan and repository map](BUILD_PLAN.md)
- [Gmail and iCloud forwarding](research/mail/README.md)
- [Apple Pay capture](research/wallet/README.md)
- [Research and experiments](research/README.md)

Created in [T3 Code](https://t3.codes).
