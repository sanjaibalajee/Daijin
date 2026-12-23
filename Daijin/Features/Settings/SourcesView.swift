import DaijinCore
import SwiftUI

/// What fills the ledger. Sources that don't exist yet say so instead of
/// offering buttons that do nothing.
struct SourcesView: View {
    /// Closes Settings and shows Review.
    var openReview: () -> Void
    @Environment(AppModel.self) private var model

    private let planned = ["Apple Pay", "Statements", "Bank SMS"]

    var body: some View {
        Page {
            row("Added by you", "On")
            if model.isDemo {
                row("Gmail", "In your own ledger")
            } else if model.gmail.isAvailable {
                NavigationLink { GmailView(openReview: openReview) } label: { row("Gmail", gmailStatus) }
                    .accessibilityIdentifier("gmail")
            } else {
                row("Gmail", "Not in this build")
            }
            ForEach(planned, id: \.self) { row($0, "Later") }
            Gap()
            row("Last sync", lastSync)
            row("Checked against a statement", "Never")
        }
        .navigationTitle("Sources")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.gmail.load() }
    }

    private var lastSync: String {
        guard !model.isDemo else { return "Never" }
        return model.gmail.summary?.connection.lastSuccessAt?.stamp ?? "Never"
    }

    private var gmailStatus: String {
        if model.gmail.activity?.canStop == true { return "Checking" }
        return switch model.gmail.status {
        case .notConnected: "Off"
        case .readyToPreview: "Connected"
        case .waitingForFirstAlert: "No alerts yet"
        case .noMatches: "No payments"
        case .needsReview(let count, _): "\(count) to check"
        case .ready: "On"
        case .interrupted: "Not finished"
        case .offline: "Offline"
        case .accessExpired: "Access ended"
        case .accessMissing: "No access"
        case .needsAttention: "Try again"
        }
    }

    private func row(_ name: String, _ status: String) -> some View {
        FigureRow(name: name, figure: status).accessibilityElement(children: .combine)
    }
}
