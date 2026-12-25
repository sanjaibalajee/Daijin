import DaijinCore
import SwiftUI

/// Every place that holds a stamp, with its marks: the paw for a first visit,
/// the tally for a regular. Newest stamp first. A place opens on the map.
struct StampsView: View {
    /// Closes the profile, before the map shows the place.
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @State private var places: [Stamped]?

    struct Stamped: Identifiable, Equatable {
        var place: Place
        var stamps: [Stamp]
        var visitCount: Int

        var id: Place.ID { place.id }
        var newest: Date { stamps.map(\.earnedAt).max() ?? .distantPast }
    }

    var body: some View {
        Page {
            ForEach(places ?? []) { item in
                Button {
                    close()
                    app.showPlace(item.place.id)
                } label: {
                    StampRow(item: item)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("stamp-place")
            }
        }
        .overlay {
            if places?.isEmpty == true {
                VStack(spacing: Space.medium) {
                    CatView(pose: .sit).frame(width: 132)
                    Text("No stamps yet").foregroundStyle(Color.secondaryInk)
                }
                .accessibilityIdentifier("stamps-empty")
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

/// One line: the place, its marks beside the name, and how often.
private struct StampRow: View {
    var item: StampsView.Stamped
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.half))
            : AnyLayout(HStackLayout(spacing: Space.medium))
        layout {
            Text(item.place.name).lineLimit(typeSize.isAccessibilitySize ? nil : 2).frame(maxWidth: typeSize.isAccessibilitySize ? nil : .infinity, alignment: .leading)
            HStack(spacing: Space.small) {
                ForEach(item.stamps) { StampMark(kind: $0.kind).dynamicTypeSize(...DynamicTypeSize.xxxLarge) }
            }
            Text(visits)
                .type(.sub)
                .monospacedDigit()
                .frame(minWidth: typeSize.isAccessibilitySize ? nil : countWidth, alignment: .trailing)
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
        .frame(maxWidth: .infinity, minHeight: Row.height, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// The counts end on one line down the page, so the marks do too.
    @ScaledMetric(relativeTo: .subheadline) private var countWidth: CGFloat = 60

    private var visits: String { item.visitCount == 1 ? "1 visit" : "\(item.visitCount) visits" }

    private var spoken: String {
        let marks = item.stamps.map { $0.kind == .firstVisit ? "first visit stamp" : "regular stamp" }
        return ([item.place.name] + marks + [visits]).joined(separator: ", ")
    }
}
