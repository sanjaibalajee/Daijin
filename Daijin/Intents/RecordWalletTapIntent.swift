import AppIntents
import CoreLocation
import DaijinCore
import Foundation

/// What the user's "When I tap" automation runs. Works in the background and on
/// a locked iPhone, never opens the app, and never asks for a missing field.
///
/// Its answer can appear on the lock screen, so it never says what was paid.
///
/// Once the tap is saved it opens the half hour in which Daijin asks for the
/// photo. That asks nothing of the ledger, which is sealed while locked. A
/// `LiveActivityIntent`, because only one of those may put the half hour on the
/// Lock Screen from the background.
struct RecordWalletTapIntent: LiveActivityIntent {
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

    @Parameter(title: "Location", description: "Optional. Current Location, to find the place of your photo.")
    var location: CLPlacemark?

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$amount) at \(\.$merchant)") {
            \.$card
            \.$time
            \.$location
        }
    }

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let tap: WalletTap?
        do {
            tap = try app.wallet.save(amount: amount, merchant: merchant, card: card, time: time)
        } catch {
            throw WalletTapProblem(error)
        }
        // The tap is on disk now. Adding it to the ledger may have to wait for
        // the iPhone to be unlocked, and that is fine.
        await app.takeInWaiting()
        // Only now, with the tap safe: the window for its photo.
        if let tap {
            let spot = location?.location.map(TapSpot.init)
            await app.capture.paymentReported(tap.captureReport, coordinate: spot?.coordinate, accuracy: spot?.accuracy)
        }
        return .result(dialog: "Saved in Daijin")
    }
}

/// Says where the last tap was. The ready shortcut runs it after "Record
/// Wallet tap" and "Get Current Location", so that a location Shortcuts can't
/// get never costs the tap itself.
struct AddTapLocationIntent: AppIntent {
    static let title: LocalizedStringResource = "Add tap location"
    static let description = IntentDescription("Tells Daijin where the last Apple Pay tap was, to find the place of your photo. It stays on this iPhone and is deleted a few days later.")
    static let openAppWhenRun = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Location")
    var location: CLPlacemark?

    static var parameterSummary: some ParameterSummary {
        Summary("Add tap location \(\.$location)")
    }

    @Dependency var app: AppModel

    @MainActor
    func perform() async throws -> some IntentResult {
        if let spot = location?.location.map(TapSpot.init) {
            await app.capture.tapWasAt(spot.coordinate, accuracy: spot.accuracy)
        }
        return .result()
    }
}

/// Where Shortcuts said the iPhone was, as two numbers and how far off they may be.
private struct TapSpot {
    var coordinate: Coordinate
    var accuracy: Double?

    init(_ location: CLLocation) {
        coordinate = Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
        // A placemark made from an address has no accuracy of its own.
        accuracy = location.horizontalAccuracy > 0 ? location.horizontalAccuracy : nil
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
