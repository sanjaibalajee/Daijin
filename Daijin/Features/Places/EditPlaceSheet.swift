import DaijinCore
import SwiftUI

/// Changes or removes a place the user added: its name, its kind and its spot.
/// A starter place isn't the user's to change, so check `isAddedByUser` first.
struct EditPlaceSheet: View {
    var place: Place
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// How many visits would be left without a place. `nil` while nobody asked.
    @State private var removing: Int?
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            AddPlacePage(draft: PlaceDraft(place), title: "Edit place", action: "Save", onRemove: { askToRemove() }) { save($0) }
                .disabled(isSaving)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("edit-place-close")
                    }
                }
                .confirmationDialog(
                    "Remove \(place.name)?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible,
                    presenting: removing
                ) { _ in
                    Button("Remove place", role: .destructive) { remove() }
                } message: { visits in
                    switch visits {
                    case 0: Text("It leaves your map and your lists.")
                    case 1: Text("Its visit stays in your journal, without a place.")
                    default: Text("Its \(visits) visits stay in your journal, without a place.")
                    }
                }
        }
        .presentsProblems()
    }

    private func save(_ looked: Place) {
        var changed = place
        changed.name = looked.name
        changed.category = looked.category
        // A pin nobody moved keeps the area it had.
        if looked.coordinate.distance(to: place.coordinate) > 3 {
            changed.coordinate = looked.coordinate
            changed.neighbourhood = looked.neighbourhood
        }
        guard changed != place else { return dismiss() }
        isSaving = true
        Task {
            if await app.changePlace(changed) { dismiss() }
            isSaving = false
        }
    }

    private func askToRemove() {
        Task {
            guard let journal = app.journal else { return }
            do {
                removing = try await journal.placePage(place.id)?.visits.count ?? 0
            } catch {
                app.problem = "The place couldn’t be removed. Unlock your iPhone and try again."
            }
        }
    }

    private func remove() {
        isSaving = true
        Task {
            if await app.removePlace(place.id) { dismiss() }
            isSaving = false
        }
    }
}
