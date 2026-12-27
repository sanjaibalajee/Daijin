import DaijinCore
import SwiftUI

/// Every place that holds a stamp, like a page of a passport: by what the place
/// is, and the cat on its cushion for a regular. The towns the user has been to
/// and the seasons they were out in stand among them. Newest stamp first. A place
/// opens on the map, a town its page, a season its first visit.
struct StampsView: View {
    /// Closes the profile, before the map shows the place.
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var held: [Held]?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Space.medium, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 3)
    }

    struct Stamped: Identifiable, Equatable {
        var place: Place
        var stamps: [Stamp]
        var visitCount: Int

        var id: Place.ID { place.id }
        var newest: Date { stamps.map(\.earnedAt).max() ?? .distantPast }
    }

    /// One stamp on the page.
    enum Held: Identifiable, Equatable {
        case place(Stamped)
        case season(SeasonStamp)
        case town(TownPage)

        var id: String {
            switch self {
            case .place(let item): "place.\(item.id.rawValue)"
            case .season(let stamp): "season.\(stamp.id)"
            case .town(let page): "town.\(page.id.rawValue)"
            }
        }

        var earnedAt: Date {
            switch self {
            case .place(let item): item.newest
            case .season(let stamp): stamp.earnedAt
            case .town(let page): page.firstAt
            }
        }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .center, spacing: Space.large) {
                ForEach(held ?? []) { stamp in
                    switch stamp {
                    case .place(let item):
                        Button {
                            close()
                            app.showPlace(item.place.id)
                        } label: {
                            StampCell(item: item)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityHint("Shows the place on the map")
                        .accessibilityIdentifier("stamp-place")
                    case .season(let season):
                        Button {
                            close()
                            app.visitToShow = season.visitID
                            app.tab = .journal
                        } label: {
                            SeasonCell(stamp: season)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityHint("Opens the visit that earned it")
                        .accessibilityIdentifier("stamp-season")
                    case .town(let page):
                        NavigationLink {
                            TownView(id: page.id, close: close)
                        } label: {
                            TownCell(page: page)
                        }
                        .buttonStyle(PressableStyle())
                        .accessibilityHint("Opens the town")
                        .accessibilityIdentifier("stamp-town")
                    }
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.medium)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color.ground)
        .overlay {
            if held?.isEmpty == true {
                VStack(spacing: Space.medium) {
                    CatNote("No stamps yet", .sulk).accessibilityIdentifier("stamps-empty")
                    Button("Take a photo") { app.capture.beginFromSheet() }
                        .buttonStyle(.quietCapsule)
                        .accessibilityIdentifier("stamps-capture")
                }
            }
        }
        .navigationTitle("Stamps")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: app.journalRevision) { await load() }
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            // Worked out from the visits every time, so a deleted visit takes its stamp along.
            let visits = try await journal.visits()
            let byPlace = Dictionary(grouping: Stamp.stamps(from: visits), by: \.placeID)
            let counts = Dictionary(grouping: visits.compactMap(\.placeID)) { $0 }.mapValues(\.count)
            let known = try await journal.places()
            let found = known.compactMap { place in
                byPlace[place.id].map { Stamped(place: place, stamps: $0, visitCount: counts[place.id] ?? 0) }
            }
            let towns = try await app.travels().towns
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            held = (found.map(Held.place) + SeasonStamp.stamps(from: visits, places: known).map(Held.season) + towns.map(Held.town))
                .sorted { ($1.earnedAt, $0.id) < ($0.earnedAt, $1.id) }
        } catch is CancellationError {
            return
        } catch {
            app.problem = "Your stamps couldn’t be loaded. Unlock your iPhone and try again."
        }
    }
}

/// A season's stamp, and the city and the year it was.
private struct SeasonCell: View {
    var stamp: SeasonStamp

    var body: some View {
        VStack(spacing: Space.small) {
            StampArt(stamp.season).image
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 104)
                .rotationEffect(.degrees(Double((stamp.year + stamp.season.rawValue.count * 7) % 17) - 8))
            VStack(spacing: 0) {
                Text(stamp.season.name).lineLimit(2).multilineTextAlignment(.center)
                Text(stamp.whereAndWhen).foregroundStyle(Color.secondaryInk).monospacedDigit().multilineTextAlignment(.center)
            }
            .type(.sub)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(stamp.season.name) stamp, \(stamp.whereAndWhen)")
    }
}

/// A town's own stamp, and since when.
private struct TownCell: View {
    var page: TownPage

    var body: some View {
        let since = page.firstAt.formatted(.dateTime.month(.abbreviated).year())
        VStack(spacing: Space.small) {
            StampArt(page.town).image
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 104)
                .rotationEffect(.degrees(Double(page.town.name.count * 7 % 17) - 8))
            VStack(spacing: 0) {
                Text(page.town.name).lineLimit(2).multilineTextAlignment(.center)
                Text(since).foregroundStyle(Color.secondaryInk).monospacedDigit()
            }
            .type(.sub)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(page.town.name) stamp, since \(since)")
    }
}

/// The stamp, the place under it, and how often.
private struct StampCell: View {
    var item: StampsView.Stamped

    var body: some View {
        VStack(spacing: Space.small) {
            (isRegular ? StampArt.regular : StampArt(item.place.category)).image
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 104)
                // Pressed on by hand, so never quite straight, and the same way every time.
                .rotationEffect(.degrees(Double(item.place.name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 25) - 12))
            VStack(spacing: 0) {
                Text(item.place.name).lineLimit(2).multilineTextAlignment(.center)
                Text(visits).foregroundStyle(Color.secondaryInk).monospacedDigit()
            }
            .type(.sub)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var isRegular: Bool { item.stamps.contains { $0.kind == .regular } }
    private var visits: String { item.visitCount == 1 ? "1 visit" : "\(item.visitCount) visits" }

    private var spoken: String {
        let marks = item.stamps.map { $0.kind == .firstVisit ? "first visit stamp" : "regular stamp" }
        return ([item.place.name] + marks + [visits]).joined(separator: ", ")
    }
}
