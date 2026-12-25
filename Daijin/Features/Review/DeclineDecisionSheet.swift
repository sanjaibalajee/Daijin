import DaijinCore
import SwiftUI

/// The user confirmed a payment and the bank then reported a decline. Only the
/// user can say which one is right.
struct DeclineDecisionSheet: View {
    var row: EntryRow
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Page { EntryRowView(row: row, showsDate: true) }
                .navigationTitle("Did this go through?")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
                }
                .bottomAction {
                    VStack(spacing: Space.small) {
                        WideButton("Yes, count it") { settle(wentThrough: true) }
                        QuietButton("No, it was declined") { settle(wentThrough: false) }
                    }
                }
        }
        .presentsProblems()
    }

    private func settle(wentThrough: Bool) {
        let id = row.id
        Task {
            let saved = await model.perform(wentThrough ? "Counted" : "Not counted") {
                try await $0.settleDecline(id, wentThrough: wentThrough)
            }
            if saved { dismiss() }
        }
    }
}
