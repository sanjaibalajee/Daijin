import DaijinCore
import SwiftUI

/// "I was here": when, up to now, and nothing else. For a visit with neither a
/// photo nor a payment.
struct WasHereSheet: View {
    var place: Place
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// `nil` until another time than now was picked.
    @State private var picked: Date?
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker(
                    "When", selection: Binding { min(picked ?? app.now, app.now) } set: { picked = $0 }, in: ...app.now,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.graphical)
                .padding(.horizontal, Space.page)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("was-here-when")
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.ground)
            .navigationTitle("When were you here?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("was-here-close")
                }
            }
            .bottomAction {
                WideButton("Add visit") { add() }
                    .disabled(isAdding)
                    .accessibilityIdentifier("was-here-add")
            }
        }
        .presentationDetents([.large])
        .presentsProblems()
    }

    private func add() {
        isAdding = true
        Task {
            if await app.wasHere(place, at: picked ?? app.now) { dismiss() }
            isAdding = false
        }
    }
}
