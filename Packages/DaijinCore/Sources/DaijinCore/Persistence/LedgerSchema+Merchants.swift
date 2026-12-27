import Foundation
import GRDB

extension LedgerSchema {
    /// Brings stored payments up to the shops Daijin knows now. Register this as a
    /// new migration whenever `KnownShops` or how a name is read changes.
    ///
    /// Reads and writes named columns only, since later versions may add some.
    /// Kinds, amounts and what the user chose or taught stay as they are.
    /// `payeeRule` and `shopWithoutVisits` came later and are keyed by names too,
    /// so a refresh after "v11.answers" has to bring their keys along.
    static func refreshMerchants(_ db: Database) throws {
        // Two spellings with a rule each may be one shop now. The newer rule is
        // what the user wanted last.
        var rules: [String: Row] = [:]
        for rule in try Row.fetchAll(db, sql: "SELECT * FROM merchantRule ORDER BY createdAt, merchantKey") {
            let merchant = MerchantIdentity(name: rule["merchantName"])
            rules[merchant.canBeRemembered ? merchant.key : rule["merchantKey"]] = rule
        }
        try db.execute(sql: "DELETE FROM merchantRule")
        for (key, rule) in rules {
            try db.execute(
                sql: "INSERT INTO merchantRule (merchantKey, merchantName, categoryID, createdAt) VALUES (?, ?, ?, ?)",
                arguments: [key, rule["merchantName"], rule["categoryID"], rule["createdAt"]]
            )
        }

        let categories = Set(try String.fetchAll(db, sql: "SELECT id FROM category"))
        // An entry without a key has a stand-in for a name.
        for entry in try Row.fetchAll(db, sql: """
            SELECT id, kind, merchantName, merchantKey, categoryID, categorySource FROM ledgerEntry WHERE merchantKey <> ''
            """) {
            let id: String = entry["id"], merchant = MerchantIdentity(name: entry["merchantName"])
            if merchant.key != entry["merchantKey"] {
                try db.execute(sql: "UPDATE ledgerEntry SET merchantKey = ? WHERE id = ?", arguments: [merchant.key, id])
            }

            let kind = LedgerEntry.Kind(rawValue: entry["kind"])
            let source: String? = entry["categorySource"], current: String? = entry["categoryID"]
            guard kind?.isCategorizable == true, source == nil || source == LedgerEntry.CategorySource.alias.rawValue else { continue }
            let rule: String? = merchant.canBeRemembered ? rules[merchant.key].map { $0["categoryID"] } : nil
            guard let category = rule ?? merchant.knownCategoryID?.rawValue, categories.contains(category),
                  category != current else { continue }
            let decided: LedgerEntry.CategorySource = rule == nil ? .alias : .rule
            try db.execute(
                sql: "UPDATE ledgerEntry SET categoryID = ?, categorySource = ? WHERE id = ?", arguments: [category, decided.rawValue, id]
            )
        }

        // Overlapping statements recognize a row by its shop.
        for row in try Row.fetchAll(db, sql: "SELECT importID, ordinal, signature, candidate FROM statementRow") {
            let candidate: String = row["candidate"]
            guard let row = try? StoredName(json: candidate, old: row) else { continue }
            try db.execute(
                sql: "UPDATE statementRow SET signature = ? WHERE importID = ? AND ordinal = ?",
                arguments: [row.signature, row.importID, row.ordinal]
            )
        }
    }

    /// The parts of a statement row its signature is made of.
    private struct StoredName {
        private struct Candidate: Decodable {
            var merchantText: String
            var referenceValue: String?
        }

        var importID: String
        var ordinal: Int
        var signature: String

        init(json: String, old: Row) throws {
            let candidate = try JSONDecoder().decode(Candidate.self, from: Data(json.utf8))
            importID = old["importID"]
            ordinal = old["ordinal"]
            signature = StatementRowRecord.signature(shop: candidate.merchantText, reference: candidate.referenceValue)
        }
    }
}
