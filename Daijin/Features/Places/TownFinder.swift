import DaijinCore
import SwiftUI

/// Any town in India, found by its name, for a map that goes there.
struct TownFinder: View {
    /// The one the map stands over.
    var chosen: Town.ID?
    var onPick: (Town) -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        let towns = app.atlas.towns(in: "IN", matching: text)
        NavigationStack {
            Page {
                ForEach(towns) { town in
                    Button {
                        dismiss()
                        onPick(town)
                    } label: {
                        ChoiceRow(name: town.name, isChosen: town.id == chosen).contentShape(.rect)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityAddTraits(town.id == chosen ? .isSelected : [])
                    .accessibilityIdentifier("town")
                }
            }
            .overlay {
                if towns.isEmpty { CatNote("No towns found", .map).accessibilityIdentifier("towns-none") }
            }
            .navigationTitle("Town")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("town-close")
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Town")
            .autocorrectionDisabled()
            .task { await app.loadAtlas() }
        }
        .presentationDetents([.large])
    }
}
