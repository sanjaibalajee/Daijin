# Apple Pay at shops in India

**Make the iPhone tap the first input.** Expense27 should use it to show a provisional purchase quickly, preserve the merchant the customer recognizes, and match it to the right card as stronger evidence arrives. Keep independent SMS and iCloud Mail capture for UPI, debit, physical cards and missing taps.

## What is established

- [Apple documents a per-card transaction trigger](https://support.apple.com/en-in/guide/shortcuts/apd65c67538a/ios) and [allows automatic execution](https://support.apple.com/en-in/guide/shortcuts/apd602971e63/ios). It is a user-created personal automation. This is prospective capture. It provides no general import of old Wallet purchases.
- [Axis Bank](https://www.axis.bank.in/payments/payment-methods/apple-pay) describes support for eligible Visa and Mastercard credit cards and advises checking bank alerts or account history when the terminal disagrees with the iPhone. [HSBC India](https://www.hsbc.bank.in/credit-cards/apple-pay/) lists eligible retail credit cards and excludes debit and corporate cards. Keep the debit-card path independent. No assumption about which bank issued the user's primary credit card is needed.
- [Apple distinguishes Wallet and physical card numbers](https://support.apple.com/en-in/118270) and [recommends issuer records for accuracy](https://support.apple.com/en-in/104954). The strongest way to identify the funding account here is to have the user select it when setting up the automation for that card. Avoid guessing from suffixes. [FinanceKit](https://developer.apple.com/financekit/) does not establish India account access.

The exact fields, format, sign convention, permission prompts and delivery while locked remain device questions. Repository examples use different inputs. Neither an online checkout nor an Apple Watch tap is covered by this proposed iPhone shop test.

## A no-purchase setup test and the first live check

1. Prototype a Shortcuts action called **Record Wallet tap**. It should accept an Expense27 card selected during setup, the original amount as optional text, merchant if present, optional Wallet label, event time if present and a separate receipt time. Keep the raw value in memory just long enough to parse it. Return a generic status such as “Saved for matching” only after a successful local database write.
2. On the iPhone, go to **Shortcuts → Automation → + → Transaction → When I Tap**, select a single card, and choose automatic execution. Add the action and assign the corresponding Expense27 card. Repeat for the other card if needed. Look for Amount, Merchant and Card or Pass in the Shortcut Input picker. Map only the fields actually exposed. The names are from [a working project's setup guide](https://github.com/Muffy0906/firefly-money/blob/b4cb5c19960925fe2d01b267e2e437278ef9ee0a/docs/apple-pay.md#L23-L36), not a guaranteed Apple data contract.
3. Before the first purchase, invoke the action with fictional text and a demo account in a separate test ledger. Confirm the action can save without opening the app, and a missing amount queues a review. A manual shortcut tests the action alone. If the app has not been built yet, a temporary **Show Result** action using only field-presence checks on a personal phone can establish which fields arrive. Avoid exposing actual values on the lock screen.
4. During normal purchases, compare the tap with bank SMS, iCloud mail and posted activity. Track the first ten ordinary taps for each card in use and include repeats at the same shop. Record only counts, latency, field presence, amount format and disagreements in test notes. Check one locked run, one without data service where convenient, and app termination. Simulate declines, refunds and replay with synthetic fixtures. No need to deliberately trigger a real decline or make extra purchases.
5. At statement close, count missed taps, false purchases, duplicate expenses, wrong-account matches, and minutes spent correcting. Keep receipts and identifiers on the phone. Never advertise complete Wallet history or coverage on other devices based on these tests.

## Pinned code review and experiments

### GoodToNote · SwiftUI and SwiftData

This is the closest **native capture reference** of the seven projects. At [52286e4](https://github.com/zhy65401/goodToNote/tree/52286e4124f007e3902942dba65a24bc2e3c9c5d), [the App Intent](https://github.com/zhy65401/goodToNote/blob/52286e4124f007e3902942dba65a24bc2e3c9c5d/GoodToNote/IngestWalletTransactionIntent.swift#L49-L86) accepts optional merchant, amount and currency, so a missing field need not interrupt the user. There is no card parameter. [The ingest path](https://github.com/zhy65401/goodToNote/blob/52286e4124f007e3902942dba65a24bc2e3c9c5d/GoodToNote/IngestWalletTransactionIntent.swift#L105-L192) strips the sign, falls back to the base currency, uses the current time, looks up merchant memory, and directly inserts a non-pending expense for a parseable amount. A missing amount becomes a draft. Save errors are suppressed. A successful response does not prove a durable write.

[Three-way matching](https://github.com/zhy65401/goodToNote/blob/52286e4124f007e3902942dba65a24bc2e3c9c5d/GoodToNote/DuplicateDetector.swift#L111-L152) warns about possible duplicates using source, time, amount and currency. There is no merchant or funding account in the comparison. It flags drafts and does not protect the direct Wallet write from a second invocation.

I ran the upstream Wallet harness (37 assertions) and three-source duplicate harness (47 assertions). Both passed on macOS. The Wallet test ran with outbound network blocked at execution, allowing the FX fallback. I also exercised the real ingest function with an in-memory INR ledger in [WalletProbe.swift](WalletProbe.swift).

- Plain 1,23,456.78 was stored correctly. A leading ₹ or INR produced a draft. A trailing USD with no separate currency code turned 500 USD into 500 INR.
- Two identical ₹100 requests for Demo Cafe created two ledger entries. Those inputs alone cannot distinguish a replay from two real orders.
- A matching SMS at +10 minutes was flagged. At +16 minutes it was not. Email behaved similarly at +59 and +61 minutes. Treat time as supporting evidence.

No licence grant was found in the pinned root or README. Use the public source for analysis only. Write the Swift implementation independently.

### Firefly Money · Wallet to a self-hosted ledger

At [b4cb5c1](https://github.com/Muffy0906/firefly-money/tree/b4cb5c19960925fe2d01b267e2e437278ef9ee0a) the [MIT-licensed frontend](https://github.com/Muffy0906/firefly-money/blob/b4cb5c19960925fe2d01b267e2e437278ef9ee0a/LICENSE) accepts a Shortcut POST. It needs a reachable server. [The parser](https://github.com/Muffy0906/firefly-money/blob/b4cb5c19960925fe2d01b267e2e437278ef9ee0a/app/ingest.js#L26-L77) recognizes INR and the rupee symbol. [The endpoint](https://github.com/Muffy0906/firefly-money/blob/b4cb5c19960925fe2d01b267e2e437278ef9ee0a/app/ingest.js#L195-L240) prefers a chosen account, then tries a stored association and heuristic matching. It takes a negative amount as a refund, inherits previous merchant categories, and [checks for similar movements within 12 hours](https://github.com/Muffy0906/firefly-money/blob/b4cb5c19960925fe2d01b267e2e437278ef9ee0a/app/ingest.js#L153-L169).

I ran the actual JavaScript endpoint against an in-memory simulated Firefly API with fictional accounts in [firefly-probe.mjs](firefly-probe.mjs).

- Both ₹1,23,456.78 and INR 425.50 parsed. A minus sign caused a deposit. GoodToNote treats a minus as a debit. Establish sign conventions on device before relying on either.
- A second ₹100 at the same cafe on the same card six hours later returned HTTP 409. At thirteen hours it posted. This could hide a legitimate second meal.
- With fictitious accounts Axis Demo ending 1234 and HSBC Demo ending 9876, the label “Axis Visa 9876” mapped to HSBC. Last-four matching ran before the issuer word match. A saved user mapping or specific account would avoid this fallback.

## Expense27 acceptance cases

Model **funding account**, **payment method**, **evidence source** and **category** separately. A cafe purchase can be funded by an Axis credit card, paid through Apple Pay, observed by Wallet, SMS, email and a statement, and categorized as dining. The transport for three sources can be Shortcuts. Preserve each source separately.

| Scenario | Required ledger result |
| --- | --- |
| ₹425 tap, successful issuer alert, email, statement in any order | One ₹425 expense. Preserve the tap time, posted date and user-edited category. |
| ₹425 tap with no supporting evidence | A visible provisional item. Ask for review if it remains unmatched. No automatic deletion or confirmed spending. |
| Tap then issuer decline | If confidently linked, mark failed and count zero. A conflicting posted debit needs review. |
| Two ₹100 orders at the same cafe, two distinct bank references | Two purchases, ₹200 total. If references are missing, offer a reversible review instead of silently collapsing them. |
| Repeat delivery with a stable source ID | One observation. If no ID is available, treat it as a possible replay. |
| ₹500 authorization settles at ₹475 | Keep both amounts. Reconcile to ₹475 with evidence or review. Never add them together. |
| ₹500 purchase, ₹125 posted refund, ₹375 bill payment from owned bank account | ₹375 net spending. Refund reduces the original category. Bill payment is a transfer. |
| Same amount, two different cards | Keep them separate. A token suffix conflict never silently changes the funding account. |
| Missing amount or unclear currency | Keep a draft. Never infer zero or silently relabel foreign purchases as INR. |
| Bank statement only | Add the posted purchase. Leave the Apple Pay label unknown until supported. |

Use checked integer minor units and explicit currency. A verified issuer reference within a compatible account, amount, currency and event kind is stronger than time proximity. Match statement rows one-to-one. If the Wallet event lacks a shared reference, suggest a unique plausible pairing from the mapped account, amount, merchant and time. Keep weak or competing matches out of verified totals until resolved. **Home, categories, budgets and analytics must share the same spending calculation.**

## Reproduce locally

From the Expense27 root on Apple silicon with Xcode and Node 22 installed, run the commands below. The source script verifies existing local pins and fetches missing ones. The runner blocks outbound network access in both test executables. It compiles selected upstream source files in a temporary bundle and discards the bundle. No running Firefly service or personal account is required.

```sh
bash research/sources.sh
bash research/wallet/run.sh | diff -u research/wallet/results.txt -
```

[Raw results](results.txt) cover the additional local probes. Upstream harness names are GN-036_wallet and GN-039_dedup3 in [the test runner](https://github.com/zhy65401/goodToNote/blob/52286e4124f007e3902942dba65a24bc2e3c9c5d/tests/run_all.sh#L302-L342). Their original Wallet test permits a live public FX lookup. The probes exercise software functions only. They do not establish what a particular Indian iPhone supplies, or whether each tap produces an event.
