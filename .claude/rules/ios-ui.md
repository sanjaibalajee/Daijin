---
paths:
  - "Daijin/**/*.swift"
---

# Daijin iOS 18+ UI & Design Rules

- **Navigation shell**: Keep top-level navigation to three tabs (`Today`, `Activity`, `Review`) with `Settings` accessible from the top bar; hide the `Review` badge when count is zero.
- **Deployment target & Glass**: Build cleanly for **iOS 18.0** first using native SwiftUI (`NavigationStack`, `TabView`, `.sheet(item:)`, plain lists, `ContentUnavailableView`). Adopt iOS 26+ Liquid Glass (`glassEffect`, `GlassEffectContainer`) only inside `#available(iOS 26, *)` with idiomatic iOS 18 material/surface fallbacks.
- **Visual identity**: Clean and clutter-free, like the ChatGPT app: a plain white or black page with content sitting straight on it. No cards, no tinted tiles, no gradients, no dividers; separate things with space (`Page`, `Gap`, `FigureRow`). Liquid Glass only on floating controls.
- **Color**: Black, white and one gray. Persimmon appears only on the add button, today's dot and the cat. Red only for destructive actions. No category colors.
- **Type**: SF Pro only, never rounded or monospaced designs. Three sizes: the hero figure, body, and subheadline for secondary text. `.monospacedDigit()` on every rupee amount.
- **Words**: No eyebrow text, subtitles, section descriptions or explanatory footers. A row is one line: icon, name, amount. Keep words only where a choice destroys data, a control is disabled, or an amount isn't counted. Put the rest in VoiceOver labels and hints.
- **Character art**: The cat is an original character, generated as images (not drawn in code) and animated in SwiftUI. Simple, funny, brush-pen look; never glossy or generic AI-sticker style. Respect Reduce Motion.
- **Patterns to avoid**: Do not use neon/crypto dark gradients, decorative fake-glass blurs on iOS 18, eyebrow ALL-CAPS monospace labels, numbered `01/02/03` section tags, pill-button walls, or vanity pie charts on `Today`.
- **Accessibility & polish**: Enforce 44×44pt minimum tap targets, Dynamic Type scaling, Light + Dark mode semantic colors, VoiceOver labels on icon-only controls, and SwiftUI `@Observable` state without legacy `ObservableObject` boilerplate.
