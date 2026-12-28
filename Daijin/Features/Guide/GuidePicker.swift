import DaijinCore
import SwiftUI

/// The places a guide is of, in the order they were ticked.
struct GuideDraft: Identifiable {
    let id = UUID()
    var choices: [GuidePlace]
}

/// Which of the user's places go into a guide: three to six they have been to,
/// of one town or of one part of it. The order they are ticked in is the order
/// they are numbered in.
struct GuidePicker: View {
    /// The one it begins with, where there is enough for a guide.
    var home: Town
    @Environment(AppModel.self) private var app
    /// Every town with enough places, the one with most of them first.
    @State private var towns: [GuideTown]?
    /// The one chosen here.
    @State private var chosen: Town.ID?
    @State private var area: String?
    @State private var ticked: [Place.ID] = []
    /// The user changed the ticks, so another read leaves them.
    @State private var isTouched = false
    @State private var draft: GuideDraft?

    private var town: GuideTown? {
        towns?.first { $0.id == chosen } ?? towns?.first { $0.id == home.id } ?? towns?.first
    }
    private var shown: [GuidePlace] {
        let local = town?.places ?? []
        return area.map { area in local.filter { $0.area == area } } ?? local
    }
    private var isFull: Bool { ticked.count >= Guide.most }

    var body: some View {
        Page {
            if let towns, let town { scope(towns, town) }
            ForEach(shown) { row($0) }
        }
        .overlay {
            if towns != nil, shown.count < Guide.least {
                CatNote("A guide needs three places in one town", .map).accessibilityIdentifier("guide-empty")
            }
        }
        .bottomAction {
            if shown.count >= Guide.least {
                WideButton("Next") {
                    let choices = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    draft = GuideDraft(choices: ticked.compactMap { choices[$0] })
                }
                .disabled(ticked.count < Guide.least)
                .accessibilityIdentifier("guide-next")
            }
        }
        // Says why the button waits, and why a seventh can't be ticked.
        .navigationTitle("Pick 3 to 6 places")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(Haptic.selection, trigger: ticked) { _, _ in isTouched }
        .task(id: app.journalRevision) { await load() }
        .sheet(item: $draft) { GuideView(choices: $0.choices) }
    }

    /// "Chennai", or a part of it with enough places for a guide of its own.
    private func scope(_ towns: [GuideTown], _ town: GuideTown) -> some View {
        Menu {
            ForEach(towns) { town in
                Section {
                    Button(town.town.name) { look(at: town, area: nil) }
                    ForEach(town.areas, id: \.self) { area in Button(area) { look(at: town, area: area) } }
                }
            }
        } label: {
            HStack(spacing: Space.small) {
                Text(area ?? town.town.name).fontWeight(.semibold)
                Image(systemName: "chevron.down").type(.stamp).foregroundStyle(Color.secondaryInk).accessibilityHidden(true)
            }
            .frame(minHeight: Row.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Where, \(area ?? town.town.name)")
        .accessibilityIdentifier("guide-where")
    }

    private func row(_ choice: GuidePlace) -> some View {
        let number = ticked.firstIndex(of: choice.id).map { $0 + 1 }
        return Button { tick(choice.id) } label: {
            HStack(spacing: Space.small) {
                PlaceLine(symbol: choice.place.category.symbol, name: choice.place.name, detail: area == nil ? choice.area : nil, tint: choice.place.category.tint)
                Image(systemName: number.map { "\($0).circle.fill" } ?? "circle")
                    .imageScale(.large)
                    .foregroundStyle(number == nil ? Color.secondaryInk : .primary)
                    .accessibilityHidden(true)
            }
            .opacity(number == nil && isFull ? 0.4 : 1)
        }
        .buttonStyle(PressableStyle())
        .disabled(number == nil && isFull)
        .accessibilityElement(children: .combine)
        .accessibilityValue(number.map { "Number \($0)" } ?? "Not picked")
        .accessibilityAddTraits(number == nil ? [] : .isSelected)
        .accessibilityIdentifier("guide-place")
    }

    private func tick(_ id: Place.ID) {
        isTouched = true
        if let index = ticked.firstIndex(of: id) { ticked.remove(at: index) } else if !isFull { ticked.append(id) }
    }

    private func look(at town: GuideTown, area: String?) {
        chosen = town.id
        self.area = area
        isTouched = false
        tickMostVisited()
    }

    /// The most visited to begin with, a full picture without being a crowded one.
    /// Where the user keeps their visits to themselves is theirs to tick.
    private func tickMostVisited() { ticked = shown.filter { !$0.isPrivate }.prefix(4).map(\.id) }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            await app.loadCatalogue()
            await app.loadAtlas()
            let next = GuideTown.all(of: try await journal.guidePlaces(catalogue: app.catalogue, atlas: app.atlas))
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            // The town on screen stays, whichever has the most places now.
            let before = town?.id
            towns = next
            chosen = chosen ?? before
            if let area, town?.areas.contains(area) != true { self.area = nil }
            let known = Set((town?.places ?? []).map(\.id))
            if isTouched { ticked.removeAll { !known.contains($0) } } else { tickMostVisited() }
            #if DEBUG
            // `-profilePage guide-picture` goes on to the picture.
            if JournalDebug.profilePage == "guide-picture", draft == nil, ticked.count >= Guide.least {
                draft = GuideDraft(choices: shown.filter { ticked.contains($0.id) })
            }
            #endif
        } catch is CancellationError {
            return
        } catch {
            app.problem = "Your places couldn’t be loaded. Unlock your iPhone and try again."
        }
    }
}
