import AppIntents
import DaijinCore
import Foundation

/// What an automation runs when Wallet shows a notification, which also covers
/// Apple Pay in apps and on the web, where nothing is tapped. The same rules as
/// for a bank's SMS: only parsed fields are saved, and the answer says nothing.
///
/// There is no date to fill in. An automation runs right away, and Shortcuts gives
/// up on the whole action, and so on the payment, when it can't convert a date.
struct AddWalletNotificationIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add Wallet notification"
    static let description = IntentDescription("Reads a payment notification from Wallet and saves the payment in Daijin. The text isn’t kept.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Text", description: "The notification, or only its body.", inputOptions: .init(multiline: true))
    var body: String?

    @Parameter(title: "Title")
    var heading: String?

    @Parameter(title: "Subtitle")
    var subtitle: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add Wallet notification \(\.$body)") {
            \.$heading
            \.$subtitle
        }
    }

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let (body, title, subtitle) = (body, heading, subtitle)
        return .result(dialog: try await BankMessageProblem.answer(app.walletNotices, in: app, isEmpty: [title, subtitle, body].joinedText) { now in
            BankDelivery.notice(
                PaymentNotice(title: title, subtitle: subtitle, body: body, receivedAt: now), from: .walletNotice
            )
        })
    }
}

/// The same for a bank's own app.
struct AddBankNotificationIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add bank app notification"
    static let description = IntentDescription("Reads a payment notification from a bank’s app and saves the payment in Daijin. The text isn’t kept.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Text", description: "The notification, or only its body.", inputOptions: .init(multiline: true))
    var body: String?

    @Parameter(title: "Title")
    var heading: String?

    @Parameter(title: "Subtitle")
    var subtitle: String?

    @Parameter(title: "App", description: "Optional. Helps when the text doesn’t name the bank.")
    var source: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add bank app notification \(\.$body)") {
            \.$heading
            \.$subtitle
            \.$source
        }
    }

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let (body, title, subtitle, source) = (body, heading, subtitle, source)
        return .result(dialog: try await BankMessageProblem.answer(app.bankNotices, in: app, isEmpty: [title, subtitle, body].joinedText) { now in
            BankDelivery.notice(
                PaymentNotice(title: title, subtitle: subtitle, body: body, app: source, receivedAt: now), from: .bankNotice
            )
        })
    }
}

/// Tries the same steps with a made-up notification. It uses a folder and a
/// ledger of its own, so nothing real can change.
struct TryNotificationIntent: AppIntent {
    static let title: LocalizedStringResource = "Try a sample notification"
    static let description = IntentDescription("Checks that Daijin can save a payment notification, without adding anything.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Dependency private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await app.walletNotices.trySample()
        guard app.walletNotices.sample == .worked else { throw BankMessageProblem.notSaved }
        return .result(dialog: "It works. Nothing was added.")
    }
}

private extension [String?] {
    var joinedText: String { compactMap(\.self).joined() }
}
