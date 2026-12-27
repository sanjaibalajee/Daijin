import ActivityKit
import AppIntents
import Foundation

/// The half hour after a payment, on the Lock Screen and in the Dynamic Island:
/// where it was, and until when a photo answers it. It has no field for what
/// was paid, and never gets one.
nonisolated struct PhotoWait: ActivityAttributes {
    /// Nothing changes while it stands. The time counts down by itself.
    struct ContentState: Codable, Hashable, Sendable {}

    /// The window it is about.
    var window: String
    /// The place, or the shop. `nil` when the payment named none.
    var name: String?
    var opensAt: Date
    var closesAt: Date
}

/// "Not now" beside the countdown. iOS runs it in the app, without opening it.
struct NotNowIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Not now"
    static let isDiscoverable = false

    @Parameter(title: "Payment") var window: String

    init() {}

    init(window: String) { self.window = window }

    @MainActor
    func perform() async throws -> some IntentResult {
        await AppDoor.notNow?(window)
        return .result()
    }
}
