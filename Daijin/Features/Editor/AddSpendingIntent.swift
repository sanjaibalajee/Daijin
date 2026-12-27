import AppIntents

/// Opens a new payment, ready for its amount. It asks for no amount itself, so Siri
/// never hears or keeps one.
struct AddSpendingIntent: AppIntent {
    static let title: LocalizedStringResource = "Add spending"
    static let description = IntentDescription("Opens Daijin at a new payment, ready for the amount.")
    static let openAppWhenRun = true

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        guard app.isMoneyShown else {
            app.problem = "Money is put away. You can bring it back in Settings."
            return .result()
        }
        FrontScreen.clear()
        // Writing down a payment is using Money.
        if app.preferences.money == .undecided { app.preferences.money = .on }
        app.moneyPath = []
        app.tab = .money
        app.wantsEntry = true
        return .result()
    }
}
