---
paths:
  - "Packages/DaijinCore/**/*.swift"
---

# Ledger, Parser, and Reconciliation Rules

- Represent every amount as signed integer minor units (`Money` / `Int64` paise) with explicit currency; keep purchase amount, settlement amount, and FX metadata distinct.
- Validate and filter before storing: drop OTPs, promos, and reminders (one exception: a card bill's amount and due date, and a card's limit, kept as proposals the user confirms); classify failed/declined and scheduled/upcoming payments out of spend before amount extraction.
- Reject exact replays using scoped source IDs (for example, Gmail account + message ID, or statement file identity + row index). Never merge two purchases solely by amount + date.
- Preserve issuer references, payment status, and parser version on every `Observation`; never derive card last-four digits by concatenating separate masked digit groups.
- Keep `DaijinCore` free of UIKit/SwiftUI dependencies so `swift test --package-path Packages/DaijinCore` runs fast and headless on macOS.
- Write tests with Swift Testing (`import Testing`, `@Test`, `#expect`) using synthetic or redacted inputs only. Cover Indian lakh/crore grouping (`₹1,23,456.78` -> `12_345_678` paise) and all source arrival orders.
