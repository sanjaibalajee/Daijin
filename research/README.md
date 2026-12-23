# Expense27 · An iPhone spending tracker for Axis and HSBC India

Initial research · 23 December 2026

**Updated direction** — The [build plan](../BUILD_PLAN.md) and [Gmail review](mail/README.md) supersede the original onboarding sequence below. Start with one source. Use Gmail for catch-up and add Wallet for immediate shop feedback. The original seven repositories and three new mail references are pinned together.

**Start with Apple Pay taps in shops.** Capture each tap as a provisional purchase on the iPhone. Enrich it with bank SMS and iCloud Mail, then verify against posted statements. Capture UPI and debit independently through bank alerts and statements. A user should be able to tap a number, see which purchases contributed, check which accounts are covered through which date, and correct a mistake once.

For someone who wants help today, benchmark [Spendot](https://apps.apple.com/in/app/spendot-sms-expense-tracker/id6835794928) first. Its listing advertises SMS and email through Shortcuts. [PennyWise](https://apps.apple.com/in/app/pennywise-ai-expense-tracker/id6793073167) is the open-source SMS baseline. [iLekka](https://apps.apple.com/in/app/ilekka-expense-tracker/id6766097186) also advertises SMS and iCloud storage. [Fold describes Gmail for card alerts](https://help.fold.money/hc/en-us/articles/17447765364114-How-does-Fold-track-my-credit-card-transactions), a less direct fit for an iCloud mailbox. These are product claims. I did not install the apps or test bank connectivity.

## Findings from seven local checkouts

GPT-6.2 Sol traced the original five projects. Two additional Wallet projects were reviewed and tested separately. All revisions are pinned in [sources.sh](sources.sh). Running it from the project root verifies the checkouts in `.research-repos/` and fetches missing ones. That directory is excluded from the Expense27 repository.

| Research | Most important design consequence |
| --- | --- |
| [Apple Pay, GoodToNote and Firefly Money](wallet/README.md) | Bind each Wallet automation to a selected card. Record the amount text and currency carefully. Repeated taps and identical real orders are different cases. |
| [Sol review of PennyWise and BankSMSParser](sol-pennywise.md) | The same card purchase can appear in a spending filter and be absent from a default budget. Use one calculation everywhere and classify repayments separately. |
| [Sol review of Pckt](sol-pckt.md) | A Shortcut can deliver a Wallet event, SMS or email. Keep capture channel separate from transport so cross-source matching works on iPhone. |
| [Sol review of Actual Budget and statementparser](sol-reconciliation.md) | Prefer stable references and one-to-one matching. Never mark a statement complete if a row or page failed to parse, even with an apparently valid running balance. |

**First experiment** — Test Wallet field delivery on an iPhone with one eligible Axis or HSBC India card. Verify what data arrives while locked. Then replay one shop purchase, a second identical purchase and a partial refund through Wallet, SMS, email and statement inputs in different orders. The [Wallet field guide and acceptance cases](wallet/README.md) specify the expected totals. This research has not exercised a real device or private financial data.

## The first week

1. Start with the last **two complete card cycles** and matching bank statements, including the account that paid the card. Include both sides only when available. Let the user identify which issuer supplies the main card and which accounts fund UPI. Pick one category to control, such as food delivery, and set a weekly limit.
2. In Files, import an [Axis credit card CSV](https://application.axis.bank.in/webforms/axis-support/sub-issues/Cards-Credit-missedpymt-2.aspx) when applicable. Axis lists PDF, XLS and CSV through internet banking. [HSBC India](https://www.hsbc.bank.in/help/faqs/mobile-banking/) documents downloadable account and card statements and PDF sharing. Start with the actual HSBC layout for the product used. Verify the Axis deposit export separately. Never assume a card CSV describes a savings account.
3. Configure [Transaction → When I Tap](https://support.apple.com/en-in/guide/shortcuts/apd65c67538a/ios) separately for each Wallet card in use. Bind it explicitly to the funding account. Keep tap-only purchases provisional. Show any unconfirmed amount outside posted spending.
4. In Shortcuts, guide the user through a personal **Message** automation for each relevant bank sender if selectable. Otherwise test a narrow phrase found in actual alerts, such as “Axis Bank Card” or “HSBC Debit Card”. Cover additional wording separately. Indian sender prefixes and suffixes can vary. Pass only the matched message content and available sender to a background **Import bank alert** App Intent, and select automatic execution where available.
5. With iCloud Mail enabled in Apple Mail, create **Email** automations scoped to that account and actual bank alert addresses, optionally narrowed by subject. Pass subject, body when available, sender and received time to the same action with source set to email. Test each bank with real incoming mail. An empty or truncated body must surface as a gap. Offer explicit paste and file import. Avoid asking for an Apple Account password, forwarding to a server, or treating an emailed statement as a purchase.
6. Show the last successful import per source, with a sample test and a short fix guide. After one week compare with posted activity. At cycle close, import statements again and surface missing, unmatched and conflicting items. Keep transfers and unresolved debits visible. Measure how many corrections the user needs before expanding coverage.

[Apple’s trigger options](https://support.apple.com/guide/shortcuts/communication-triggers-apdd711f9dff/ios) and [automation settings](https://support.apple.com/guide/shortcuts/add-automations-apdfbdbd7123/ios) support this design. Multiple trigger criteria must all match. The user sets up the personal automations. [App Intents](https://developer.apple.com/documentation/appintents/getting-started-with-the-app-intents-framework) exposes the receiving action. Test content delivery, permissions and locked execution on physical devices. A successful trigger alone says nothing about body completeness or missed messages.

## What to show when spending gets away from you

- **Home** shows this week's flexible spending against a user-set target, the amount remaining and days left. Show posted and provisional portions separately. Highlight one explanation, such as six more delivery orders than the prior comparable week, with the purchases one tap away. Avoid a daily allowance calculated from incomplete accounts.
- **Review** groups unresolved entries by payee, sorted by rupees at stake. A ₹6,000 UPI payment to a person matters more than ten ₹10 corrections. Show the money awaiting classification next to the total. Answer once, preview other matches and choose “Just this one” or “Remember for this payee”. Allow undo.
- **Coverage** shows the last reconciled date for each bank account and card, the latest alert time, missing statement rows and unresolved differences. A current timestamp alone cannot prove completeness.
- **Weekly review** separates controllable habits from rent, insurance and annual renewals. Compare equal elapsed periods, label unusually large one-offs and allow an optional 80% budget nudge. Show count × average ticket so users can distinguish higher prices from more frequent purchases.

## Accounting rules

Example only, with fictional issuer roles. A ₹1,200 purchase made by tapping an iPhone with an HSBC card appears in Wallet, SMS, email and a statement. Match those to one purchase. A ₹1,200 Axis UPI payment to the user's own HSBC card settles the debt. The corresponding credit on the card is the other side of that transfer. A ₹200 merchant refund reduces net shopping to **₹1,000**. Another ₹75 debit-card purchase brings total net spending to **₹1,075**. Cash leaving the bank and consumption are different reports.

| Event | Treatment |
| --- | --- |
| OTP, promotion, mandate setup, upcoming debit, decline, failed payment | Reject as a purchase before extracting money. If a failure also reports an actual debit, hold it for reversal or statement review. |
| Apple Pay tap | Treat Apple Pay as the payment method on the underlying card. A tap alone does not prove final settlement. |
| Card purchase, UPI payment or debit-card purchase | One expense. Store payment method separately from the funding account and category. A RuPay card used via UPI is one card-funded purchase. |
| Own-account transfer or verified credit card payment | Link both legs and exclude from consumption. Do not classify a generic UPI payment or every payment through a bill app as a transfer. |
| Refund, reversal or reimbursement | Link to the original where possible. Retain the dated credit and show the net effect separately. An unmatched credit needs review before it offsets a category. |
| ATM withdrawal, wallet load, investment | Track cash or asset movement separately. Add cash purchases explicitly. Count fees and interest as spending. |
| EMI | If the full purchase is included, principal repayments reduce the debt. If history is missing, ask how the original was handled. Show monthly cash commitments separately. |

### Matching and categorization

1. Keep a small **observation** for each source and a separate **transaction** that may have several observations. Store money in integer paise for INR, original currency, effective and posting dates, source, bank, masked instrument hint, direction, lifecycle, reference type and parser version. Do not invent suffix digits by joining groups around masking. Preserve user overrides across imports.
2. Reject replays by stable source ID when available. For files, use file identity plus row position for exact reimports. Match overlapping files by stable bank IDs or one-to-one row comparisons preserving repeated identical purchases. For messages without IDs, identical text alone is weak evidence.
3. Prefer bank reference or UPI RRN within compatible account, currency, amount, direction and event type. Guard against conflicting IDs. Where no reference exists, suggest a match from merchant, instrument, amount and time. Compare event time separately from delayed email and posting dates. Surface ties. Never merge two ₹100 purchases just because they occurred together. Keep provisional duplicates out of the confirmed total and show the disputed amount.
4. Reconcile posted rows one-to-one. A statement can add a missed fee, replace a preauthorisation with the posted amount or flag an unmatched alert. For deposits check opening + credits − debits = closing. For cards check previous outstanding + purchases + fees + interest − payments − credits against closing outstanding, including issuer-specific adjustments. Also check row counts, subtotals and periods. A zero difference can mask offsetting errors. Stage uncertain imports for review.
5. Categorize only after interpreting the transaction. Priority runs from explicit transaction edit to saved user rule, exact verified merchant or UPI ID, merchant alias and optional local suggestion. Keep original descriptors separate from display names. A processor, bank handle or person alone does not reveal purpose. Separate Swiggy food from Instamart when the evidence allows. Keep Amazon flexible. A payment to a friend can be rent, a shared meal or a transfer.
6. Start with dining and delivery, groceries, transport, shopping, housing and utilities, subscriptions, health, travel, entertainment, fees and other. Mark recurring, shared, work and reimbursable as separate attributes. Learn from confirmed corrections. Only introduce on-device ML if it lowers review effort on held-out examples without sacrificing precision. Keep amounts, payment status and transfer decisions deterministic.

## Source review and local experiments

| Project and pinned code | What is useful | Decision |
| --- | --- | --- |
| [PennyWise iOS App Intent](https://github.com/sarim2000/pennywiseai-tracker/blob/74750215de75dbe04692ade8b1a07a8bcc107f7f/iosApp/iosApp/App/PennyWiseIntents.swift#L17-L75) and [parser dispatch](https://github.com/sarim2000/pennywiseai-tracker/blob/74750215de75dbe04692ade8b1a07a8bcc107f7f/parser-core/src/main/kotlin/com/pennywiseai/parser/core/bank/BankParserFactory.kt#L208-L225) | Background App Intent, optional sender, separate attempt and success status, issuer parsers shared with iOS. | Closest reference. AGPL-3.0. Evaluate a compatible contribution or separate licence if reusing it. |
| [BankSMSParser](https://github.com/rahatsayyed/BankSMSParser/blob/30d1597685c4bccf4f1d4e7caf7ba1da2abece46/src/BankParserFactory.ts#L253-L267) | Easy to probe, separate issuer handlers, derives from PennyWise. | The two implementations share ancestry. This is an older TypeScript port, not independent confirmation. Package declares AGPL-3.0. |
| [Pckt](https://github.com/pritam-ravani/pckt/blob/38984f77bd8a1cf58ff708e211cb250f75245511/lib/ingestion/dedup/dedup_engine.dart#L48-L126) | Scores timing, account, merchant and channel. Recognises both banks in its [email sender map](https://github.com/pritam-ravani/pckt/blob/38984f77bd8a1cf58ff708e211cb250f75245511/lib/ingestion/parser/email_senders.dart). | GPL-3.0. Its score can reach 0.90 from amount, direction, proximity and different channels alone, above the 0.75 threshold. Require stronger evidence. [README](https://github.com/pritam-ravani/pckt/tree/38984f77bd8a1cf58ff708e211cb250f75245511) calls iOS untested. |
| [Actual Budget](https://github.com/actualbudget/actual/blob/3829a8e5e95d0dd281f840a60907d1c03304d2b0/packages/loot-core/src/server/accounts/sync.ts#L843-L958) | Runs rules, matches imported IDs within accounts, then searches date and amount candidates while tracking consumed matches. | MIT. Good model for repeat imports and user overrides. Narrow matching for alerts. |
| [statementparser](https://github.com/iharshlalakiya/statementparser/blob/82858d9ceeebd9c4bcc0e0509be5113ab8e88bc9/src/statementparser/parsers/axis.py) | Axis PDF table extraction and [balance checking](https://github.com/iharshlalakiya/statementparser/blob/82858d9ceeebd9c4bcc0e0509be5113ab8e88bc9/src/statementparser/features/balance_checker.py). | MIT. Its [Axis unit tests](https://github.com/iharshlalakiya/statementparser/blob/82858d9ceeebd9c4bcc0e0509be5113ab8e88bc9/tests/test_parsers/test_axis.py) check metadata. Rows can be skipped. No HSBC parser in this checkout. |

**What ran locally.** Twelve synthetic SMS strings went through each project's parser factory, using Kotlin/JVM and Node respectively. Eight purchases tested INR amount, a spend-compatible type, merchant and the two UPI references where applicable. Four non-purchases required no transaction. The test accepts CREDIT for card spending in these libraries. It does not evaluate account identity, dates or category accuracy.

| Check | PennyWise | BankSMSParser |
| --- | ---: | ---: |
| Correct purchase amounts | 8/8 | 8/8 |
| Correct merchant names | 6/8 | 5/8 |
| Ignored non-purchases | 3/4 | 2/4 |
| Cases meeting all requirements | 9/12 | 7/12 |

Both counted a failed ₹120 payment as an expense. The port also counted an upcoming ₹499 debit. Both missed the Axis UPI merchant and used the account descriptor for an Axis POS purchase. Both returned 6010 for an account ending in a masked group followed by 010. Do not rely on that as four verified digits. These examples are deliberately small, partly informed by public fixture formats and include invented edge cases. **They are not estimates of real-world accuracy or tests of either full app.** The [Wallet tests](wallet/results.txt) and [statement probes](statement-probe.py) ran separately. Pckt and Actual Budget received source review only.

See [the case definitions](probe.cjs), [JVM adapter](Probe.kt) and [recorded output](results.txt). To reproduce from this directory with Git, Node 22, npm, Kotlin 2.4.21 and a JDK, run the following in a temporary directory. The original JVM run invoked the Kotlin compiler via its embeddable JAR with the same source roots and datetime dependency.

```sh
research_dir="$PWD"
work="$(mktemp -d)"
cd "$work"
git clone --quiet https://github.com/rahatsayyed/BankSMSParser.git
git -C BankSMSParser checkout --quiet 30d1597685c4bccf4f1d4e7caf7ba1da2abece46
npm exec --yes --package=esbuild@0.25.12 -- esbuild BankSMSParser/src/BankParserFactory.ts --bundle --platform=node --outfile=factory.cjs
node "$research_dir/probe.cjs" factory.cjs
git clone --quiet https://github.com/sarim2000/pennywiseai-tracker.git pennywise
git -C pennywise checkout --quiet 74750215de75dbe04692ade8b1a07a8bcc107f7f
curl -fsSL https://repo.maven.apache.org/maven2/org/jetbrains/kotlinx/kotlinx-datetime-jvm/0.8.0/kotlinx-datetime-jvm-0.8.0.jar -o datetime.jar
kotlinc pennywise/parser-core/src/commonMain/kotlin pennywise/parser-core/src/main/kotlin "$research_dir/Probe.kt" -cp datetime.jar -include-runtime -d probe.jar
node "$research_dir/probe.cjs" --jvm "probe.jar:datetime.jar"
```

## Release plan and boundaries

**Personal prototype.** Use SwiftUI, a shared Swift package for parsing and ledger logic, SQLite with transactional writes, App Intents, Files import and PDFKit for text PDFs. Start with one card and its payer account. Build a dry-run import with totals, a review queue, reimport tests and weekly spending before a large dashboard. A user should get value from statements even if they skip automation. Include a per-card Wallet App Intent and a common spending calculation for Home, budgets and analytics. Begin with independent code. Review licence and distribution terms before incorporating third-party code.

**Private beta.** Add the second issuer and test Wallet, SMS and email separately and together on physical devices. Test screen locked, after reboot, app closed, sender variants, late mail, HTML-only messages, duplicate triggers, backdated postings, disputed holds, refunds crossing cycles, EMI conversions, UPI on credit and two identical purchases. Test password-protected documents with a transient local password. Never silently accept a partially parsed statement. Do not ask testers for inbox dumps. Use consented redacted examples, synthetic regression tests and local reconciliation metrics.

**Proposed launch criteria, not measured results.** For each supported product, reconcile two complete cycles per tester. Require no unexplained difference in paise, no duplicate spending on repeated imports, no known false merges or counted OTPs, declines or repayments in regression tests. Track alert coverage by count and value against statement purchases *before* filling gaps. Separately measure automatic category precision, share left for review and minutes per week. Initial goals are at least 95% correct auto-labels and under five minutes of review per week. Report sample sizes and missed amounts. If capture is unreliable, keep that channel optional and describe coverage accurately.

**Privacy and distribution.** Process on device, discard raw text after extraction by default, and keep raw messages, credentials, OTPs and individual payment data out of logs, analytics and notifications. Protect database files and keys. Test locked writes and explicitly decide what can be stored before unlock. Set a backup policy before claiming data never leaves the phone. Provide local export, erase and opt-in diagnostics. An iCloud mailbox does not require syncing the ledger to iCloud. Before public release, review [Apple guidelines 3.2.1(viii) and 5.1.1(ix)](https://developer.apple.com/app-store/review/guidelines/) for money management, sensitive information and legal-entity submission, plus applicable Indian privacy obligations. Prepare a privacy policy, accurate data disclosures and synthetic review data. This is a product plan, not a finding of legal compliance or App Store approval.

**What to defer**

- General inbox access. [IdentityLookup](https://developer.apple.com/documentation/identitylookup/sms-and-mms-message-filtering) is for filtering unknown senders and cannot write to the host's shared container. [TelephonyMessagingKit](https://developer.apple.com/documentation/TelephonyMessagingKit) requires EU account and location for end users. [FinanceKit](https://developer.apple.com/financekit/) does not list India. HSBC UK coverage does not establish HSBC India coverage.
- Mail credentials or automatic forwarding. [iCloud rules](https://support.apple.com/en-gb/guide/iphone/iph02be4f1c8/ios) can sort incoming alerts for review. [IMAP](https://support.apple.com/en-ie/102525) is possible but an app-specific password is a broader grant than a single folder. Avoid routing sensitive email through an Expense27 backend.
- Direct Indian Account Aggregator integration. [Sahamati's registry](https://sahamati.org.in/fip-fiu-in-account-aggregators-ecosystem/) lists Axis and HSBC as live participants. It does not establish coverage of a particular card. [FIU eligibility](https://sahamati.org.in/faq/) and [purpose codes](https://sahamati.org.in/aa-community-guidelines-purpose-codes/) constrain access. Revisit only with an eligible regulated participant, a permissible use case and confirmed product coverage.
- A general AI assistant. Test whether people keep reviewing spending, and whether the tool changes one habit. If they do, test a paid upgrade for multi-account reconciliation and custom insights. Avoid trading user trust for ads or lending referrals.
