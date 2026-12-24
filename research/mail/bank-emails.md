# What Axis and HSBC emails contain

Learned in December 2026 from a year of real Axis and HSBC India mail. Every number, name and amount below is made up.
Readers live in `DaijinCore/Email/`; the exact patterns are in `BankAlertFormat.swift` with synthetic tests in `BankEmailTests.swift`.

## Payments

| Mail | Useful content | Watch out |
| --- | --- | --- |
| Axis card, "INR 425 spent on credit card no. XX0000" | Amount, shop, card digits, date and time, available limit, total limit | Shop cut at 11 characters: `ZEPTO MARKE`, `DISTRICT DI`, or ending on a space |
| Axis account, "INR 340.50 was debited from your A/c" | `UPI/P2M/<ref>/<name>` is a shop, `UPI/P2A/…` a person, `PUR/`, `SHOP`, terminal code = debit card | Shop cut at about 20 (UPI) or 22 (card) characters. The debit card's own number is never printed, only the account's |
| HSBC card, "Credit Card Transaction Alert" | Amount, shop, card digits, available limit, amount due | Has a date but no time. Shop cut at 25. Wording moved from "has been used for" to "was used for" |
| Axis reversal and refund | `REFUND/`, `PUR REV`, `UPI/CRADJ`, card reversal | Comes back as money in, but is a refund. `UPI/CRADJ` is a UPI payment that failed and is only taken off if that payment was read too |

- Gateways hide the shop: `RAZ*`, `PYU*`, `PHP*`, `CAS*`, `PAY*`. Zomato and Blinkit may be charged as `ETERNAL`, Zepto as `KIRANAKART`,
  Amazon as `ASSPL`, BookMyShow as `BIGTREE`. See `KnownShops.swift`, and extend that list (with a new migration) for new shops.
- CRED takes card bills, shops and rent under one name, so it is asked about and never counted by itself.
- Banks change their sender domains (`axisbank.com` became `axis.bank.in`) and wording. Expect this to happen again.
- An empty Gmail search answers HTTP 204, not an empty list.

## Limits

Kept as a `CardSnapshot` beside the payment they came with. A limit is only used after the user agreed to it in Review.

- **Axis**, in card alerts: `Available Limit*: INR 90000 Total Credit Limit*: INR 100000`, with a note that both cover **all** Axis credit cards
  together. So the limit belongs to the bank's cards as a group. The total changed during the year, so the newest one counts.
- **HSBC**, in card alerts: `Available limit: INR 90000 Amount due: INR 10000.` There is no total, but available + due gave the same total in
  all 74 alerts seen. "Amount due" here is everything owed now, **not** the bill. Daijin proposes
  the sum as the limit.
- A declined Axis payment prints only the available limit.

Both are the bank's own figures at that moment. They are better than adding up purchases, which misses history, repayments and holds.

## Bills

Read by `CardBillFormat.swift` into a `CardBill` that waits in Review. Two emails about one card and due date make one bill.

| Mail | Content |
| --- | --- |
| Axis `cc.statements@…`, "Your Axis Bank … Credit Card Statement ending XX00 - June 2026" | HTML table flattened to `Total Amount Due INR Minimum Amount Due (INR) Payment Due Date (DD-MM-YYYY) 12345.67 Dr 247 Dr 05/07/2026`. The date is DD/MM/YYYY |
| HSBC `creditcardstatement@mail.…` and "Statement Ready Notification" | Only says a statement exists. No amount or due date. The PDF is locked |
| HSBC "Reminder: Payment due on your HSBC Credit Card" | `ending with 0000 by 15-JAN-2026. Total amount due: INR 12,345.67 Minimum amount due: INR 617.28`. Came one day after the statement in the one cycle seen |
| HSBC "Confirmation: Credit card payment posted" | `your payment of INR 12,345.67 for your HSBC Credit Card ending 0000 was successfully posted … on 12-JAN-2026`. The card side of a repayment |
| HSBC "We have received credits on your HSBC credit card" | `We have received credits of ₹ 12,345.67 on your HSBC credit card ending with 0000 on 12/01/2026`. Doesn't say whether it was a payment or a refund, so it is always asked about |

- With nothing to pay, Axis prints `0 0 05/03/2026`, without `Dr`. A credit balance may print `Cr` (not seen).
- The statement day and the due day each move by a day between months. Read the date, never compute it.
- The Axis subject has two card digits only. Match with the issuer, and ask if two cards fit.

## Money in

`your A/c no. XX0000 has been credited with INR 50000.00 on 01-12-2026 at 10:00:00 IST by NEFT/<ref>/<name>`. The rail and name follow
`by`: `NEFT/…`, `UPI/P2A/<ref>/<name>`, `UPI/P2M/…`. `REFUND/`, `PUR REV` and `UPI/CRADJ` are refunds. Money from `UPI/P2M/…`, a shop, is always asked about.
The other layout is a table: `Amount Credited: INR 340.50`, `Account Number: XX0000`, `Date & Time: 01-12-26, 10:00:00 IST`,
`Transaction Info: UPI/P2A/<ref>/<name>/<bank>/UPI`.

Most UPI credits are friends paying back, so call it "money in", never "income" or "salary", unless the user says so. Large ones can
come from the user's own account at another bank. The user can mark those as their own transfer.

An Axis debit `by CreditCard Payment XX 0000` names the card it paid by its last four digits.

## Traps

- A payment counts by itself only if its format is in `BankEmailReader.provenFormats` **and** the bank's DKIM signature survived. Formats join
  that list only after a redacted real sample passes. Mail forwarded by hand never has the signature. Whether the iCloud rule keeps it is
  **not checked yet**: a new payment that waits under "Bank emails" in Review means it was lost.
- After a parser update, `IgnoredReason.worthRetrying` lists which emails are read again.
- Forwarding only covers new mail, and only what the iCloud rule matches. Statement, reminder and credit mail come from other senders and
  subjects than card alerts, so the rule must include them.
- Not read on purpose: forex card mail, "AutoPay activated", card adverts.
