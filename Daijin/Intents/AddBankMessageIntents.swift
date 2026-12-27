import AppIntents
import DaijinCore
import Foundation

/// What the user's Message automation runs. Works in the background and on a
/// locked iPhone, never opens the app, and never asks for a missing field.
///
/// The text is read in memory and only a payment's parsed fields are saved. The
/// answer can appear on the lock screen, so it never says what the message was.
///
/// A `LiveActivityIntent` for the same reason as "Record Wallet tap".
struct AddBankSMSIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add bank SMS"
    static let description = IntentDescription("Reads a bank’s SMS and saves its payment in Daijin. The text isn’t kept.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Message", inputOptions: .init(multiline: true))
    var message: String?

    @Parameter(title: "Sender", description: "Optional. Helps to tell a bank from someone else.")
    var sender: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add bank SMS \(\.$message)") { \.$sender }
    }

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = message, sender = sender
        return .result(dialog: try await BankMessageProblem.answer(app.sms, in: app, isEmpty: message) {
            BankDelivery.sms(message ?? "", sender: sender, receivedAt: $0)
        })
    }
}

/// The same for an Email automation, for people who don't connect Gmail.
struct AddBankEmailIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Add bank email"
    static let description = IntentDescription("Reads a bank’s email and saves its payment in Daijin. The text isn’t kept.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Body", inputOptions: .init(multiline: true))
    var body: String?

    @Parameter(title: "Sender")
    var sender: String?

    @Parameter(title: "Subject")
    var subject: String?

    @Parameter(title: "Date received", description: "Leave empty to use the time this runs.")
    var received: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Add bank email \(\.$body) from \(\.$sender)") {
            \.$subject
            \.$received
        }
    }

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let (body, sender, subject, received) = (body, sender, subject, received)
        return .result(dialog: try await BankMessageProblem.answer(app.mail, in: app, isEmpty: body) { now in
            BankDelivery.mail(body ?? "", sender: sender, subject: subject, receivedAt: min(received ?? now, now))
        })
    }
}

/// Tries the same steps with a made-up message. It uses a folder and a ledger of
/// its own, so nothing real can change.
struct TryBankSMSIntent: AppIntent {
    static let title: LocalizedStringResource = "Try a sample SMS"
    static let description = IntentDescription("Checks that Daijin can save a bank SMS, without adding anything.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Dependency private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await app.sms.trySample()
        guard app.sms.sample == .worked else { throw BankMessageProblem.notSaved }
        return .result(dialog: "It works. Nothing was added.")
    }
}

struct TryBankEmailIntent: AppIntent {
    static let title: LocalizedStringResource = "Try a sample email"
    static let description = IntentDescription("Checks that Daijin can save a bank email, without adding anything.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Dependency private var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        await app.mail.trySample()
        guard app.mail.sample == .worked else { throw BankMessageProblem.notSaved }
        return .result(dialog: "It works. Nothing was added.")
    }
}

/// Failures Shortcuts can show, without any detail of the message.
enum BankMessageProblem: Error, CustomLocalizedStringResourceConvertible {
    case turnedOff
    case notSaved
    /// The automation passed nothing on, so it is set up wrongly.
    case empty

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .turnedOff: "Not saved. First turn this on in Daijin’s Settings, under Money, Where payments come from."
        case .notSaved: "Not saved. Paste the message in Daijin yourself."
        case .empty: "Not saved. The action got no text. Set its first field to Shortcut Input."
        }
    }

    @MainActor
    static func answer(
        _ model: MessageModel, in app: AppModel, isEmpty text: String?, _ read: (Date) -> BankDelivery.Reading
    ) async throws -> IntentDialog {
        let saved: BankDelivery?
        do {
            if model.inbox.isOn, text?.allSatisfy(\.isWhitespace) ?? true { throw empty }
            saved = try model.keep(read)
        } catch let problem as BankMessageProblem {
            throw problem
        } catch {
            throw error as? MessageInboxError == .turnedOff ? turnedOff : notSaved
        }
        guard let saved else { return "Nothing to add" }
        // It is on disk now. Adding it to the ledger may have to wait for the
        // iPhone to be unlocked, and that is fine.
        await app.takeInWaiting()
        // A payment just made at a shop the user has placed before opens the
        // half hour for its photo, as a tap does. Anything else asks for nothing.
        if let report = saved.captureReport {
            await app.capture.paymentReported(report, needsRememberedShop: true)
        }
        return "Saved in Daijin"
    }
}
