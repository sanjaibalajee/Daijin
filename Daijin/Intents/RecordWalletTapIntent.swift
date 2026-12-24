import AppIntents
import DaijinCore
import Foundation

/// What the user's "When I tap" automation runs. Works in the background and on
/// a locked iPhone, never opens the app, and never asks for a missing field.
///
/// Its answer can appear on the lock screen, so it never says what was paid.
struct RecordWalletTapIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Wallet tap"
    static let description = IntentDescription("Saves an Apple Pay tap in Daijin, for the card chosen there.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Amount", description: "The transaction’s amount, with its currency.")
    var amount: String?

    @Parameter(title: "Merchant")
    var merchant: String?

    @Parameter(title: "Card", description: "Only used to notice another bank’s card.")
    var card: String?

    @Parameter(title: "Time", description: "Leave empty to use the time of the tap.")
    var time: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$amount) at \(\.$merchant)") {
            \.$card
            \.$time
        }
    }

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        do {
            try app.wallet.save(amount: amount, merchant: merchant, card: card, time: time)
        } catch {
            throw WalletTapProblem(error)
        }
        // The tap is on disk now. Adding it to the ledger may have to wait for
        // the iPhone to be unlocked, and that is fine.
        await app.takeInWaiting()
        return .result(dialog: "Saved in Daijin")
    }
}

/// Tries the same steps with a made-up tap. It uses a folder and a ledger of its
/// own, so nothing real can change.
struct TryWalletTapIntent: AppIntent {
    static let title: LocalizedStringResource = "Try a sample tap"
    static let description = IntentDescription("Checks that Daijin can save a tap, without adding anything.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Dependency private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await app.wallet.trySample()
        guard app.wallet.sample == .worked else { throw WalletTapProblem.notSaved }
        return .result(dialog: "It works. Nothing was added.")
    }
}

/// Failures Shortcuts can show, without any detail of the purchase.
enum WalletTapProblem: Error, CustomLocalizedStringResourceConvertible {
    case turnedOff
    case notSaved

    init(_ error: any Error) {
        self = error as? WalletInboxError == .turnedOff ? .turnedOff : .notSaved
    }

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .turnedOff: "Not saved. Turn on Apple Pay in Daijin’s Settings first."
        case .notSaved: "Not saved. Add this purchase in Daijin yourself."
        }
    }
}
