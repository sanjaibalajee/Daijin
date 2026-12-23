import DaijinCore
import Foundation

/// Places a tab can push to.
enum LedgerRoute: Hashable {
    case entry(LedgerEntry.ID)
    case awaiting(DateInterval)
    case week(DateInterval)
    case day(DateInterval)
    case change(ChangeEvidence)
}

/// The two periods behind a largest-change claim.
struct ChangeEvidence: Hashable {
    var category: SpendingCategory
    var current: DateInterval
    var previous: DateInterval

    init(_ change: SpendingChange) {
        category = change.category
        current = change.currentInterval
        previous = change.previousInterval
    }
}
