import DaijinCore
import SwiftUI

/// Where the user lives, which decides what is a trip. The town they picked at the
/// first launch until they say otherwise, or worked out from their visits; any town
/// of the world can be found.
struct HomeTownsView: View {
    @Environment(AppModel.self) private var app
    @State private var travels: Travels?
    @State private var hasFailed = false
    @State private var text = ""

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var homes: [Town] { travels?.homes ?? [] }
    /// The sample person lives where the sample says.
    private var isFixed: Bool { app.isDemo }

    var body: some View {
        Page {
            if let travels {
                if typed.isEmpty {
                    if isFixed { Text("Only your own journal’s home can be changed").type(.sub).frame(minHeight: Row.height) }
                    ForEach(homes) { row($0) }
                    // Where they have been, one tap away.
                    ForEach(travels.towns.map(\.town).filter { town in !homes.contains { $0.id == town.id } }) { row($0) }
                    if !app.homeTowns.isEmpty, !isFixed {
                        Gap()
                        Button { app.homeTowns = [] } label: { ActionRow(symbol: "arrow.counterclockwise", title: "Work it out from my visits") }
                            .buttonStyle(PressableStyle())
                            .accessibilityIdentifier("homes-reset")
                    }
                } else {
                    ForEach(found) { row($0) }
                }
            }
        }
        .overlay {
            if travels != nil {
                if !typed.isEmpty, found.isEmpty {
                    Text("No towns found").foregroundStyle(Color.secondaryInk).accessibilityIdentifier("homes-none")
                } else if typed.isEmpty, homes.isEmpty, travels?.towns.isEmpty == true {
                    CatNote("Search for your town", .pin).accessibilityIdentifier("homes-empty")
                }
            }
        }
        .showsFailure($hasFailed, isBlank: travels == nil) { await load() }
        .navigationTitle("Home towns")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Town")
        .autocorrectionDisabled()
        .task(id: app.journalRevision) { await load() }
        .sensoryFeedback(Haptic.selection, trigger: app.homeTowns)
        // A payment at a shop named like a known place may be a visit now.
        .onChange(of: app.homeTowns) { Task { await app.keepJournal() } }
    }

    private var found: [Town] { app.atlas.towns(matching: typed, country: homes.first?.country ?? "IN") }

    private func row(_ town: Town) -> some View {
        let isHome = homes.contains { $0.id == town.id }
        return Button { toggle(town, isHome: isHome) } label: { ChoiceRow(name: name(town), isChosen: isHome).contentShape(.rect) }
            .foregroundStyle(isFixed && !isHome ? Color.secondaryInk : .primary)
            .buttonStyle(PressableStyle())
            // Everybody lives somewhere: the last one can only be exchanged.
            .disabled(isFixed || (isHome && homes.count == 1))
            .accessibilityAddTraits(isHome ? .isSelected : [])
            .accessibilityIdentifier("home-town")
    }

    /// "Goa", and "Suva, Fiji" abroad: many a name is there twice.
    private func name(_ town: Town) -> String {
        town.country == homes.first?.country ? town.name : "\(town.name), \(TravelWords.country(town.country))"
    }

    private func toggle(_ town: Town, isHome: Bool) {
        let now = homes.map(\.id)
        app.homeTowns = isHome ? now.filter { $0 != town.id } : now + [town.id]
        text = ""
    }

    private func load() async {
        do {
            let found = try await app.travels()
            guard !Task.isCancelled else { return }
            withAnimation(travels == nil ? nil : Motion.gentle(Motion.move)) { travels = found }
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("Your towns", isBlank: travels == nil)
        }
    }
}
