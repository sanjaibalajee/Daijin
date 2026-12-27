import DaijinCore
import SwiftUI

/// Every stamp the user holds, each in its own ink, like a page of a passport: by
/// what the place is, and the cat on its cushion for a regular. The towns the user
/// has been to and the seasons they were out in stand among them. Newest stamp
/// first. A place opens on the map, a town its page, a season its first visit.
struct StampsView: View {
    /// Closes the profile, before the map shows the place.
    var close: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var held: [HeldStamp]?
    @State private var hasFailed = false
    /// The stamps come down once, when the page has them.
    @State private var hasLanded = false

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: Space.medium, alignment: .top), count: typeSize.isAccessibilitySize ? 1 : 3)
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, alignment: .center, spacing: Space.large) {
                ForEach(Array((held ?? []).enumerated()), id: \.element.id) { index, stamp in
                    cell(stamp).lands(hasLanded, after: index)
                }
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.medium)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .pageGround()
        .overlay {
            if held?.isEmpty == true {
                VStack(spacing: Space.medium) {
                    CatNote("No stamps yet", CatMotion.Clip.stamp).accessibilityIdentifier("stamps-empty")
                    Button("Take a photo") { app.capture.beginFromSheet() }
                        .buttonStyle(.quietCapsule(.persimmon))
                        .accessibilityIdentifier("stamps-capture")
                }
            }
        }
        .showsFailure($hasFailed, isBlank: held == nil) { await load() }
        .navigationTitle("Stamps")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(Haptic.stamp, trigger: hasLanded)
        .task(id: app.journalRevision) { await load() }
    }

    @ViewBuilder
    private func cell(_ stamp: HeldStamp) -> some View {
        switch stamp {
        case .place(let item):
            let visits = Counted.visits(item.visitCount)
            Button {
                close()
                app.showPlace(item.place.id)
            } label: {
                StampCell(stamp: stamp, name: item.place.name, detail: visits)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(([item.place.name] + item.stamps.map { $0.kind == .firstVisit ? "first visit stamp" : "regular stamp" } + [visits]).joined(separator: ", "))
            .accessibilityHint("Shows the place on the map")
            .accessibilityIdentifier("stamp-place")
        case .season(let season):
            Button {
                close()
                app.visitToShow = season.visitID
                app.tab = .journal
            } label: {
                StampCell(stamp: stamp, name: season.season.name, detail: season.whereAndWhen)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("\(season.season.name) stamp, \(season.whereAndWhen)")
            .accessibilityHint("Opens the visit that earned it")
            .accessibilityIdentifier("stamp-season")
        case .town(let page):
            let since = page.firstAt.formatted(.dateTime.month(.abbreviated).year())
            NavigationLink {
                TownView(id: page.id, close: close)
            } label: {
                StampCell(stamp: stamp, name: page.town.name, detail: since)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("\(page.town.name) stamp, since \(since)")
            .accessibilityHint("Opens the town")
            .accessibilityIdentifier("stamp-town")
        }
    }

    private func load() async {
        guard let journal = app.journal else { return }
        do {
            let records = try await journal.records()
            let found = try await journal.heldStamps(travels: try await app.travels(records: records), calendar: app.calendar, records: records)
            guard !Task.isCancelled, journal.kind == app.ledger else { return }
            held = found
            hasLanded = true
        } catch is CancellationError {
            return
        } catch {
            hasFailed = app.couldNotLoad("Your stamps", isBlank: held == nil)
        }
    }
}

/// The stamp, what it is of under it, and how often or since when.
private struct StampCell: View {
    var stamp: HeldStamp
    var name: String
    var detail: String

    var body: some View {
        VStack(spacing: Space.small) {
            InkStamp(art: stamp.art).rotationEffect(.degrees(stamp.turn))
            VStack(spacing: 0) {
                Text(name).lineLimit(2).multilineTextAlignment(.center)
                Text(detail).foregroundStyle(Color.secondaryInk).monospacedDigit().multilineTextAlignment(.center)
            }
            .font(TextRole.sub.font)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
    }
}

extension HeldStamp {
    var art: StampArt {
        switch self {
        case .place(let item): item.isRegular ? .regular : StampArt(item.place.category)
        case .season(let stamp): StampArt(stamp.season)
        case .town(let page): StampArt(page.id)
        }
    }

    /// Pressed on by hand, so never quite straight, and the same way every time.
    var turn: Double { Double(id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 25) - 12 }
}
