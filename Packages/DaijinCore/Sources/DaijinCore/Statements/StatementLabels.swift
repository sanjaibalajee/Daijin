import Foundation

/// The words Daijin recognizes on a statement. A label has to be the whole cell:
/// "Description" must never be taken for a "Cr" column.
enum StatementLabels {
    enum Column: Hashable { case date, details, reference, amount, side, debit, credit, balance }

    enum Label: Equatable {
        case opening, closing, brought, carried, period, statementDate, digits, rowCount
        case total(Set<StatementTotals.Group>)
        /// Printed near the totals, but part of no sum.
        case unrelated
    }

    static func normalized(_ text: String) -> String {
        MailText.flattened(text.lowercased()).trimmingCharacters(in: CharacterSet(charactersIn: " :.*"))
    }

    static func column(_ text: String) -> Column? { columns[normalized(text)] }
    static func label(_ text: String, isCard: Bool) -> Label? {
        let text = normalized(text)
        return (isCard ? cardLabels[text] : accountLabels[text]) ?? sharedLabels[text]
    }

    private static func table<Value>(_ entries: [(Value, [String])]) -> [String: Value] {
        Dictionary(entries.flatMap { value, names in names.map { ($0, value) } }, uniquingKeysWith: { first, _ in first })
    }

    private static let columns: [String: Column] = table([
        (.date, ["date", "transaction date", "txn date", "tran date", "trans date"]),
        (.details, [
            "transaction details", "details", "description", "particulars", "narration", "transaction particulars",
            "transaction description", "details of transaction",
        ]),
        (.reference, ["reference", "reference no", "reference number", "ref no", "chq no", "cheque no", "chq/ref no"]),
        (.amount, ["amount", "amount (inr)", "amount in inr", "amount (rs)", "amount (rs.)", "amount(inr)", "transaction amount", "amount (₹)"]),
        (.side, ["debit/credit", "dr/cr", "cr/dr", "dr / cr", "debit / credit", "type"]),
        (.debit, ["debit", "debits", "withdrawal", "withdrawals", "debit amount", "withdrawal amount", "debit (inr)", "dr"]),
        (.credit, ["credit", "credits", "deposit", "deposits", "credit amount", "deposit amount", "credit (inr)", "cr"]),
        (.balance, ["balance", "running balance", "balance (inr)", "balance amount", "bal"]),
    ])

    private static let sharedLabels: [String: Label] = table([
        (.period, ["statement period", "period", "statement for the period", "transaction period", "account statement period"]),
        (.statementDate, ["statement date", "statement generation date", "date of statement"]),
        (.rowCount, ["number of transactions", "transaction count", "total transactions", "no. of transactions", "no of transactions"]),
        (.unrelated, [
            "minimum payment due", "minimum amount due", "payment due date", "due date", "credit limit", "available credit limit",
            "available limit", "cash limit", "available cash limit", "total credit limit", "reward points", "average balance",
        ]),
    ])

    private static let cardLabels: [String: Label] = table([
        (.opening, ["previous balance", "opening balance", "previous outstanding", "previous statement balance", "previous statement dues"]),
        (.closing, [
            "closing balance", "total payment due", "total amount due", "total outstanding", "closing outstanding",
            "new balance", "current outstanding", "total dues",
        ]),
        (.total([.purchases]), ["purchases", "total purchases", "new purchases", "retail purchases"]),
        (.total([.purchases, .cash]), ["purchases and cash advances", "purchases & cash advances"]),
        (.total([.cash]), ["cash advance", "cash advances", "cash withdrawals"]),
        (.total([.fees]), ["fees", "fees and charges", "fees & charges", "other charges", "charges", "taxes and fees"]),
        (.total([.interest]), ["interest", "interest charges", "finance charges", "finance charge"]),
        (.total([.fees, .interest]), [
            "other debit & charges", "other debits & charges", "fees and interest", "fees, charges and interest", "fees, taxes & interest charges",
        ]),
        (.total(StatementTotals.debits), ["total debits", "debits", "purchases & debits", "purchases/debits", "new debits"]),
        (.total([.payments]), ["payments", "payments received", "total payments", "payment received"]),
        (.total([.credits]), ["credits", "refunds", "refunds and credits", "refunds & credits", "other credits"]),
        (.total([.payments, .credits]), ["payments and credits", "payments & credits", "total credits", "payments/credits"]),
        (.digits, ["card number", "card no", "credit card number", "credit card no"]),
    ])

    private static let accountLabels: [String: Label] = table([
        (.opening, ["opening balance"]),
        (.brought, ["balance brought forward", "brought forward", "b/f"]),
        (.carried, ["balance carried forward", "carried forward", "c/f"]),
        (.closing, ["closing balance"]),
        (.total(StatementTotals.debits), ["total debits", "total debit", "total withdrawals", "transaction total debit"]),
        (.total([.payments, .credits]), ["total credits", "total credit", "total deposits", "transaction total credit"]),
        (.digits, ["account number", "account no", "savings account number", "a/c no"]),
    ])
}
