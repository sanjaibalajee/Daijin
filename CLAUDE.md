@AGENTS.md

## Claude Code & Opus 5.6 workflow

- **State the plan first**: Before calling tools on a multi-step change, share a 1–2 sentence plan, then carry out the work autonomously. Report minor side effects instead of pausing; ask first only for destructive or irreversible steps.
- **Testing cadence**: Run targeted tests for what you changed once, then run the full `DaijinCore` test suite once at the end. Do not re-run passing suites or benchmark alternatives unless asked.
- **Effort calibration**: Default effort is `medium` (set in `.claude/settings.json`). Raise to `/effort high` or `/effort xhigh` for tricky parser, dedup, or statement-reconciliation bugs; drop to `/effort low` for quick sketches or renames; use `ultrathink` for a single hard turn.
- **Visual craft**: When building or polishing SwiftUI views, attach or inspect simulator screenshots and push beyond plain defaults—follow `.claude/rules/ios-ui.md` and the skills in `.claude/skills/`.
- **Spec review & session hygiene**: Before finishing a milestone, run the read-only `reviewer` subagent (`.claude/agents/reviewer.md`) against `BUILD_PLAN.md`. Use `/clear` between unrelated tasks and `/doctor` periodically to keep context lean.
- Personal machine overrides belong in `CLAUDE.local.md` and `.claude/settings.local.json` (both gitignored).
