import DaijinCore
import SwiftUI

/// The ways Daijin hears of a payment soon enough to ask for its photo. Each is
/// a source of Settings, which has more of them and keeps their setup pages.
enum HearingWay: String, CaseIterable, Identifiable, Hashable {
    case applePay = "apple-pay", sms = "bank-sms", bankNotices = "bank-notifications", gmail

    var id: Self { self }

    var name: String {
        switch self {
        case .applePay: "Apple Pay"
        case .sms: "Bank text messages"
        case .bankNotices: "My bank’s app"
        case .gmail: "Bank emails in Gmail"
        }
    }

    var symbol: String {
        switch self {
        case .applePay: "wave.3.right"
        case .sms: "message"
        case .bankNotices: "bell"
        case .gmail: "envelope"
        }
    }

    var tint: Tint {
        switch self {
        case .applePay: .iris
        case .sms, .bankNotices: .leaf
        case .gmail: .rose
        }
    }

    /// Whether this iPhone and this build have it.
    func isOffered(in app: AppModel) -> Bool {
        switch self {
        case .applePay, .sms: true
        case .bankNotices: app.bankNotices.isSupported
        case .gmail: app.gmail.isAvailable
        }
    }

    func isOn(in app: AppModel) -> Bool {
        switch self {
        case .applePay: app.wallet.isOn
        case .sms: app.sms.isOn
        case .bankNotices: app.bankNotices.isOn
        case .gmail: app.gmail.isConnected
        }
    }
}

/// Setting up what tells Daijin of a payment was asked for. The map shows it.
struct HearingAsk: Identifiable, Equatable {
    /// Straight to its page. `nil` starts at the choice.
    var way: HearingWay?
    /// Asked for on the first launch of somebody who was invited: Friends comes after it.
    var isBeforeInvitation = false

    var id: String { way?.rawValue ?? "choice" }
}

extension AppModel {
    /// Whose invitation waits until the user has a map and an account.
    var invitation: String? { social.isOffered ? social.invited : nil }

    /// Friends in front, which opens the page of whoever invited the user, or signing in before that.
    func showInvitation() {
        if invitation != nil { tab = .friends }
    }
}
