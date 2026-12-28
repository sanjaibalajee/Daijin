# Dashboard: month and week, cards, limits, bills and budget

Brief written 2026-12-24 after reading the code, a year of real bank mail and how other apps do it. Built the same day, in this order.
It is kept for the reasons behind the decisions; the code and `Daijin/README.md` say how it works now.

## What the owner asked for

- Switch between week and month, and step back through time. The app is too tied to the week.
- Spending per category and per card. Debit and credit card payments told apart. All money in and out for the period.
- A monthly budget and how much of it is spent.
- For each card: its limit, how much is used, the bill and its due date. Fetched from email where possible, saved only after the owner confirms.
- A nice view of the cards. A dashboard that looks very good: minimal as now, but with much more information about spending habits.

## Do this first: let real payments count

`BankEmailReader.provenFormats` is empty, so every payment read from email is "awaiting" and the confirmed total stays near zero.
A richer dashboard would be a richer view of ₹0.

1. Follow `CLAUDE.local.md` to fetch real mail. Put one redacted sample per format in `RedactedSamples/` (git-ignored) and add a format to
   `provenFormats` only when its sample passes. The steps are in `Daijin/README.md`. This is the standing rule; don't skip it.
2. Check on real Gmail mail whether the bank's DKIM signature survives the iCloud *rule* forwarding. By-hand forwarding always loses it. If it
   doesn't survive, tell the owner and propose a fix before building on it. Never drop the check quietly.
3. Look at confirming many alerts at once in Review. One tap for a clean batch is worth more than any chart.

## Decisions (change them if the owner says so)

| Topic | Decision |
| --- | --- |
| Tabs | Keep three, same order. `Today` becomes `Home`. Screen tests tap tabs by position. |
| Period | One Week / Month control on Home, month by default, remembered. `‹ December ›` below; tap the title to return to now. Swipe on the hero and chart only. The period carries into every screen opened from Home. |
| Calendar or card cycle | Home always uses calendar weeks and months. Only a card's own page uses its billing cycle, with dates written out: "11 Nov – 10 Dec". |
| Budget | One monthly amount for all spending, set by the user, stored with the month it starts from so past months keep theirs. Weekly limit and category targets stay, and neither is computed from the other. |
| Spent | Confirmed is the big number. Awaiting stands right beside it with its own amount and opens its list. Never add them silently. |
| Debit, credit, UPI | Classify each payment once by account kind and method, so parts add up to the total: Credit cards, Debit card, UPI, Cash, Bank transfer. Apple Pay counts under the card that paid. |
| Money in and out | A separate cash-flow query, not `SpendingLedger`. "In" leaves out refunds, own transfers and card repayments; "Out" equals spending. Show card bill payments as their own line. Say "Money in", not "Income". |
| Used of limit | The bank's own latest figure with its date, never a sum of purchases. "₹10,000 of ₹1,00,000 used · 14 Dec". "Not known" when there is none. |
| Shared limit | A limit can cover several cards of one bank (Axis says so). Show it once per group. |
| Wording | State facts: "32% of limit used". No credit score claims, no "safe to spend". |

## Home, top to bottom

1. Period control.
2. Hero total, "of ₹40,000", awaiting. Under it one chart: running total for the month against a dashed pace line, seven bars for a week.
   Without a budget, the line compares with the same days last month. Say the gap in words too ("₹2,100 over pace").
3. Next bill: "HSBC · ₹12,400 · due 5 Jan". Moves above the hero from five days before, and when overdue. Hidden once paid.
   An overdue one also goes when the user puts it away or the next statement comes.
4. The cards, in a sideways snapping row.
5. Top five categories: icon, name, amount and a thin bar on one shared scale. "All categories" opens the rest.
6. How it was paid: one segmented bar with labelled amounts for credit, debit, UPI and the rest.
7. Money in and money out.
8. Top shops, and the last few payments.

One tap deeper: every figure opens its payments, as now. All categories and shops, six months of history as paired in/out bars, a card's
page, the budget. Bills and limits are facts about today, so hide them while a past period shows. If there is no data for a part, leave the
part out; don't show zeros. Keep the cat, smaller.

**Card look:** draw our own. Real card proportions (about 1.586 : 1), flat black, white with a hairline, or gray. Bank name in the app's font,
nickname, last four digits. No logos, network marks, chips or bank colors. Spent, limit bar and due date sit below the card, not on it.

**Card page:** used of limit, this cycle's spending, bill with total, minimum, date and paid state, category split, payments, past bills.

## Rules that change

The owner asked for more than `.claude/rules/ios-ui.md` allows. Update that file first, and only this much:

- "No cards" still means no boxes behind content. Drawings of the user's payment cards are allowed.
- Rows may carry a thin bar. Charts are allowed on Home: line, bars and thin proportional bars. Still no pie or donut.
- Short group headings are allowed, in sentence case. Still no capitals-only labels, descriptions, gradients or category colors.
- Color: black, white, grays and the one accent. Never color alone; every state also has words or a symbol.

In `ledger-and-parsers.md`, "drop reminders" gets one exception: a card bill's amount and due date, as a proposal.
Everything in `AGENTS.md` stays, above all one spending query and money as whole paise.

## Data

Last migration is `v7.shops`; add new ones after it. Prefer new tables to new columns on `Account` and `LedgerInfo`, because the migration tests
insert those structs into old schemas.

- **Credit limit:** amount, which cards share it, who set it and when.
- **Card snapshot:** available, total and owed as the bank printed them, with time and source. Newest wins; an older email arriving late must not.
- **Card bill:** card, statement date, due date, total due, minimum due, state (proposed, confirmed, dismissed), source IDs. One per card and
  due date, so the statement mail and the reminder make one bill. Paid and part-paid are worked out from repayments, not stored.
- **Monthly budget:** first month and amount.
- `SpendingLine` needs account and method, so one query gives every slice.
- Also cover `deleteAllRecords`, `eraseAllRecords`, export, `deleteAccount`, undo and disconnecting a source.

## Email

Exact wording is in [`../mail/bank-emails.md`](../mail/bank-emails.md).

- Card alerts already read: also keep the limit figures.
- Bills: a new kind of reading where `.statement` is returned now, carried through import to a new Review item. Its sheet shows card, amount, minimum
  and date, all editable, with one button to save. The first limit seen is proposed the same way, and so is a changed one. Dismissing sticks.
- HSBC's statement mail has no amount. Wait for the reminder, and let the user type the bill meanwhile.
- "Payment posted" becomes the card side of a repayment and must pair with the bank side, in either order.
- Credits become money in. Refunds stay refunds. The user can mark one as their own transfer; `canBecome(.ownTransfer)` only allows outgoing today.
- Add `.statement`, `.moneyIn` and `.cardRepayment` to what is read again after a parser update, or past mail never yields anything.
- The owner's iCloud rule must forward these mails as well. Give the owner the exact senders and subjects to add.
- Fetch enough history for a first month to be complete, and say from which day data exists.

## Order of work

Stop after each step with tests passing; each is useful alone.

1. Real payments count (above).
2. Core: breakdown by account and method, cash flow, monthly budget, period history. All from shared queries, with tests that parts equal the total.
3. Home with period, hero, chart, categories, how it was paid, in and out. Then the drill-downs.
4. Email: limits, bills, repayments, money in, with Review items.
5. Cards: row, page, limits, bills.
6. A reminder before a due date, off until the user turns it on. Reuse the pattern in `NudgeModel`.
7. Demo data for all of it, screenshots in light, dark and the largest text size, then the `reviewer` agent.

## Reuse

- `SpendingPeriod`, `SpendingReport`, `spendingReport(for:)`, comparisons and gaps: `DaijinCore/Guidance/`. `SpendingView` already has the week and month
  control and steps; it is just one tap too deep.
- `LedgerFilter` has account, method and account kind. `ActivityFilterMenu.Way` has the credit and debit split.
- `Page`, `FigureRow`, `HeroAmount`, `GapNotes`, `LedgerRoute`, `Evidence`, `AppModel.perform`.
- Swift Charts: everything needed works on iOS 18. Give each chart a spoken summary with real figures, and let the whole plot area be dragged.

## Traps

- Today's "owed" is opening balance plus entries. It has no start date, so older imported mail is counted twice, and it misses repayments. Replace it with
  the bank's figure or a checked statement.
- Early in a month, compare with the same days last month, never the whole month, and hold back percentages in the first week.
- Three different amounts: the bill (fixed at statement), owed now, and available limit. Never derive one from another without saying so.
- UPI can run on a credit card.
- The weekly reminder opens the week. Keep that working when Home shows a month.
- A demo bill waiting in Review changes the demo's Review count of 4, which tests check. Seed a confirmed one.
- Screen tests rely on `week-total`, `limit-card`, `awaiting`, `change-card`, `period-total`, `Month`, `earlier`, `later`, `comparison`, `category-*`.
- Interest and late charges: show the printed due date. RBI's rule of three days before late fees is not extra time to pay.

## Sources

Apple: [charts](https://developer.apple.com/design/human-interface-guidelines/charts),
[segmented controls](https://developer.apple.com/design/human-interface-guidelines/segmented-controls),
[Apple Card activity](https://support.apple.com/102329). Copilot: [dashboard and pace line](https://help.copilot.money/en/articles/6045480-dashboard-tab).
RBI: [card directions](https://www.rbi.org.in/Scripts/BS_ViewMasDirections.aspx?id=13155). The home order and card look are our own judgment, not from these.
