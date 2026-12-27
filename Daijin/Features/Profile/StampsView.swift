import DaijinCore
import SwiftUI

/// Every place that holds a stamp, like a page of a passport: by what the place
/// is, and the cat on its cushion for a regular. Newest stamp first. A place opens on the map.
struct StampsView: View {
    /// Closes the profile, before the map shows the place.
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var places: [Stamped]?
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

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .center, spacing: Space.large) {
                ForEach(places ?? []) { item in
                    Button {
                        close()
                        app.showPlace(item.place.id)
                    } label: {
                        StampCell(item: item)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityHint("Shows the place on the map")
                    .accessibilityIdentifier("stamp-place")
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.medium)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Color.ground)
        .overlay {
            if places?.isEmpty == true {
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
            let found = try await journal.places().compactMap { place in
                byPlace[place.id].map { Stamped(place: place, stamps: $0, visitCount: counts[place.id] ?? 0) }
            }
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            places = found.sorted { ($1.newest, $0.place.name) < ($0.newest, $1.place.name) }
        } catch is CancellationError {
            return
        } catch {
            app.problem = "Your stamps couldn’t be loaded. Unlock your iPhone and try again."
        }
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
