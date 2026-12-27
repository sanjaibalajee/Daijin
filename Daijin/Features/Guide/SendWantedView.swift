import DaijinCore
import SwiftUI

/// The "Want to go" list as plain lines for a chat. All of it to begin with;
/// what isn't for this friend is unticked.
struct SendWantedView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var places: [Place]?
    /// Left out. The rest goes along, also what is saved meanwhile.
    @State private var unticked: Set<Place.ID> = []

    private var ticked: [Place] { (places ?? []).filter { !unticked.contains($0.id) } }

    var body: some View {
        NavigationStack {
            Page {
                ForEach(places ?? []) { row($0) }
            }
            .overlay {
                if places?.isEmpty == true { CatNote("Nothing saved yet", .pickPlaces, width: 220) }
            }
            .bottomAction {
                if places?.isEmpty == false {
                    ShareLink(item: Guide.text(wanted: ticked)) { WideLabel("Send as text") }
                        .prominentAction()
                        .buttonBorderShape(.capsule)
                        .disabled(ticked.isEmpty)
                        .accessibilityIdentifier("send-text")
                }
            }
            .navigationTitle("Want to go")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("send-close")
                }
            }
        }
        .sensoryFeedback(Haptic.selection, trigger: unticked)
        .task(id: app.journalRevision) { await load() }
        .presentsProblems()
    }

    private func row(_ place: Place) -> some View {
        let isOn = !unticked.contains(place.id)
        return Button {
            if isOn { unticked.insert(place.id) } else { unticked.remove(place.id) }
        } label: {
            HStack(spacing: Space.small) {
                PlaceLine(symbol: place.category.symbol, name: place.name, detail: place.neighbourhood, tint: place.category.tint)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .imageScale(.large)
                    .foregroundStyle(isOn ? .primary : Color.secondaryInk)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(PressableStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("send-place")
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            let saved = try await journal.savedPlaces()
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            places = saved
        } catch is CancellationError {
            return
        } catch {
            app.problem = "Your saved places couldn’t be loaded. Unlock your iPhone and try again."
        }
    }
}
