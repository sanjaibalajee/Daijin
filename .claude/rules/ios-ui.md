---
paths:
  - "Daijin/**/*.swift"
---

# Daijin iOS 18+ UI & Design Rules

- **Navigation shell**: Keep top-level navigation to three tabs (`Home`, `Activity`, `Review`) with `Settings` accessible from the top bar; hide the `Review` badge when count is zero.
- **Deployment target & Glass**: Build cleanly for **iOS 18.0** first using native SwiftUI (`NavigationStack`, `TabView`, `.sheet(item:)`, plain lists, `ContentUnavailableView`). Adopt iOS 26+ Liquid Glass (`glassEffect`, `GlassEffectContainer`) only inside `#available(iOS 26, *)` with idiomatic iOS 18 material/surface fallbacks.
- **Visual identity**: Clean and clutter-free, like the ChatGPT app: a plain white or black page with content sitting straight on it. No boxes behind content, no tinted tiles, no gradients, no dividers; separate things with space (`Page`, `Gap`, `FigureRow`). Drawings of the user's own payment cards are allowed: flat black, white with a hairline or gray, with no logos, chips or bank colors. Liquid Glass only on floating controls.
- **Color**: Black, white and one gray. Persimmon appears only on the add button, today in a chart and the cat. Never color alone: every state also has words or a symbol. Red only for destructive actions. No category colors.
- **Type**: SF Pro only, never rounded or monospaced designs. Three sizes: the hero figure, body, and subheadline for secondary text. `.monospacedDigit()` on every rupee amount.
- **Words**: No eyebrow text, subtitles, section descriptions or explanatory footers. Short group headings in sentence case are fine. A row is one line: icon, name, amount, and may carry a thin bar. Keep words only where a choice destroys data, a control is disabled, or an amount isn't counted. Put the rest in VoiceOver labels and hints.
- **Charts**: On `Home` and the pages it opens: a line, bars, or a thin proportional bar, in black and grays. Never a pie or donut. Each has a spoken summary with real figures, and its whole plot area can be dragged.
- **Character art**: The cat is an original character, generated as images (not drawn in code) and animated in SwiftUI. Simple, funny, brush-pen look; never glossy or generic AI-sticker style. Respect Reduce Motion.
- **Patterns to avoid**: Do not use neon/crypto dark gradients, decorative fake-glass blurs on iOS 18, eyebrow ALL-CAPS monospace labels, numbered `01/02/03` section tags, pill-button walls, or pie charts anywhere.
- **Accessibility & polish**: Enforce 44×44pt minimum tap targets, Dynamic Type scaling, Light + Dark mode semantic colors, VoiceOver labels on icon-only controls, and SwiftUI `@Observable` state without legacy `ObservableObject` boilerplate.
