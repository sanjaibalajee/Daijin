import Foundation

/// One reason a statement can't be called verified. Stored with the import, so
/// it holds places and paise, never names or numbers of cards.
public enum StatementProblem: Hashable, Codable, Sendable {
    // Found in the file.
    case unread(UnreadPlace)
    case noPeriod
    case noOpening
    case noClosing
    /// The printed balances and the rows don't add up.
    case unexplained(paise: Int64)
    /// The rows of one kind don't add up to their printed total.
    case totalDiffers(paise: Int64)
    case balanceDiffers(position: String)
    case rowCountDiffers(printed: Int, read: Int)
    case contradictoryTotals
    /// Nothing but the balance to compare with, which two missing rows of the
    /// same amount would satisfy.
    case noIndependentTotals

    // Found in the ledger.
    case toReview(count: Int)
    /// The user deleted or moved rows of this statement.
    case missingRows(count: Int)
    case changedAmounts(paise: Int64)
    /// Payments on this account in this period that the statement doesn't list.
    case notOnStatement(count: Int)
    /// It doesn't start where the one before it ended.
    case startsElsewhere(paise: Int64)
}

extension StatementReadout {
    /// Everything about the file itself that stands in the way, to the paisa.
    public var problems: [StatementProblem] {
        var problems = unread.map(StatementProblem.unread)
        if period == nil { problems.append(.noPeriod) }
        if totals.isContradictory { problems.append(.contradictoryTotals) }

        let sum = rows.reduce(Int64(0)) { $0 + $1.candidate.amount.minorUnits }
        switch (totals.openingMinor, totals.closingMinor) {
        case (let opening?, let closing?):
            // Cards: previous + purchases + fees + interest - payments - credits.
            // Accounts: opening + credits - debits. Signed amounts make it one sum.
            if opening + sum != closing { problems.append(.unexplained(paise: closing - opening - sum)) }
        case (nil, _): problems.append(.noOpening)
        case (_, nil): problems.append(.noClosing)
        }

        if let count = totals.rowCount, count != rows.count {
            problems.append(.rowCountDiffers(printed: count, read: rows.count))
        }
        for printed in totals.printed {
            let read = rows.filter { printed.groups.contains($0.group) }
                .reduce(Int64(0)) { $0 + $1.candidate.amount.magnitude.minorUnits }
            if read != printed.amountMinor { problems.append(.totalDiffers(paise: printed.amountMinor - read)) }
        }
        problems += balanceProblems
        if !hasIndependentTotals { problems.append(.noIndependentTotals) }
        return problems
    }

    private var balanceProblems: [StatementProblem] {
        guard !layout.isCard, var balance = totals.openingMinor else { return [] }
        var problems: [StatementProblem] = []
        for row in rows {
            balance += row.candidate.amount.minorUnits
            guard let printed = row.balanceMinor else { continue }
            if printed != balance {
                problems.append(.balanceDiffers(position: row.position))
                balance = printed
            }
        }
        return problems
    }

    /// Money out and money in each need a printed total of their own, or a balance
    /// after every row.
    private var hasIndependentTotals: Bool {
        if !layout.isCard, !rows.isEmpty, rows.allSatisfy({ $0.balanceMinor != nil }) { return true }
        let covered = totals.printed.reduce(into: Set<StatementTotals.Group>()) { $0.formUnion($1.groups) }
        return Set(rows.map(\.group)).isSubset(of: covered) && !covered.isDisjoint(with: StatementTotals.debits)
            && !covered.isDisjoint(with: [.payments, .credits])
    }
}
