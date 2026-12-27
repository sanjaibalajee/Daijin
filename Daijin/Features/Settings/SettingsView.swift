import DaijinCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Page {
                SettingsRows { dismiss() }
            }
            .ledgerDestinations()
            .navigationTitle(model.isDemo ? "Sample settings" : "Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentsProblems()
    }
}

/// Everything in Settings, as rows for a `Page`. Money shows them by
/// themselves and the profile under its header.
struct SettingsRows: View {
    /// Closes the sheet the rows are in, before a change of ledger or a jump to Review.
    var dismiss: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isClearingDemo = false
    @State private var addedInDemo = 0

    var body: some View {
        NavigationLink("Accounts") { AccountsView() }
        NavigationLink("Sources") {
            SourcesView {
                dismiss()
                model.openReview()
            }
        }
        .accessibilityIdentifier("sources")
        // It is about the user's own week, never the sample's.
        if !model.isDemo {
            NavigationLink("Daily pick") { PickReminderView() }
                .accessibilityIdentifier("pick-reminder")
            NavigationLink("Weekly reminder") { NudgeView() }
                .accessibilityIdentifier("weekly-reminder")
            NavigationLink("Bill reminder") { DueReminderView() }
                .accessibilityIdentifier("bill-reminder")
            NavigationLink("Photo reminder") { PhotoReminderView() }
                .accessibilityIdentifier("photo-reminder")
        }
        NavigationLink("Remembered merchants") { MerchantMemoryView() }
        NavigationLink("Export and erase") { DataView() }
            .accessibilityIdentifier("export-erase")
        NavigationLink("Acknowledgements") { AcknowledgementsView() }
            .accessibilityIdentifier("acknowledgements")
        Gap()
        ledgerSection
        CatMotion(.tail)
            .frame(width: 104)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Space.extraLarge)
    }

    @ViewBuilder
    private var ledgerSection: some View {
        if model.isDemo {
            Group {
                Button("Switch to my own ledger") {
                    leave { await model.startPersonal() }
                }
                .accessibilityIdentifier("switch-personal")
                Button("Clear sample data", role: .destructive) {
                    Task {
                        guard let count = await model.entriesAddedInDemo() else { return }
                        addedInDemo = count
                        isClearingDemo = true
                    }
                }
                .foregroundStyle(.red)
                .accessibilityIdentifier("clear-demo")
                .confirmationDialog("Clear sample data?", isPresented: $isClearingDemo, titleVisibility: .visible) {
                    if addedInDemo > 0 {
                        Button("Clear, but keep what I added") { leave { await model.clearDemo(keepingMyEntries: true) } }
                    }
                    Button(addedInDemo > 0 ? "Clear everything here" : "Clear sample data", role: .destructive) {
                        leave { await model.clearDemo(keepingMyEntries: false) }
                    }
                } message: {
                    Text(clearMessage)
                }
            }
        } else {
            Group {
                Button("Try with sample data") {
                    leave { await model.startWithDemo() }
                }
                .accessibilityIdentifier("open-demo")
            }
        }
    }

    private var clearMessage: String {
        let loss = "Accounts, merchants and limits set here go too. Your own ledger isn’t affected."
        return switch addedInDemo {
        case 0: loss
        case 1: "You added 1 entry here. \(loss)"
        default: "You added \(addedInDemo) entries here. \(loss)"
        }
    }

    private func leave(_ change: @escaping () async -> Void) {
        dismiss()
        Task { await change() }
    }
}
