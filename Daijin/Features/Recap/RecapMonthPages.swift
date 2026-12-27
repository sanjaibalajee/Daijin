import DaijinCore
import SwiftUI

// The pages a month is made of. The year begins and ends with the same ones.

struct OpeningPage: View {
    var title: String
    /// The newest first, as on the picture at the end.
    var photos: [Moment]
    var visitCount: Int
    var placeCount: Int
    var width: CGFloat
    var isSeen: Bool

    var body: some View {
        RecapLayout {
            PhotoCollage(count: photos.count, width: width, gutter: Space.half) { index, size, radius in
                MomentPhoto(moment: photos[index], place: title, radius: radius)
                    .frame(width: size.width, height: size.height)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.half) {
                Text(title).type(.title).accessibilityIdentifier("recap-title")
                RecapFigure(number: visitCount, noun: "visit", isSeen: isSeen)
                    .accessibilityIdentifier("recap-visits")
                RecapFigure(number: placeCount, noun: "place", isSeen: isSeen)
                    .accessibilityIdentifier("recap-places")
            }
        }
    }
}

struct NewPlacesPage: View {
    var places: [RecapMonth.Found]
    var width: CGFloat
    var isSeen: Bool
    var open: (RecapLink) -> Void

    var body: some View {
        RecapLayout {
            photos
            RecapFigure(number: places.count, noun: "new place", isSeen: isSeen)
                .accessibilityIdentifier("recap-new")
            FittingRows(items: places) { found in
                Button { open(.place(found.id)) } label: {
                    PlaceLine(symbol: found.place.category.symbol, name: found.place.name, detail: found.place.neighbourhood, isStacked: true)
                }
                .buttonStyle(PressableStyle())
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("recap-new-place")
            }
        }
    }

    /// Up to three of them side by side. One alone is as large as the first
    /// photo of the opening page.
    @ViewBuilder
    private var photos: some View {
        let shown = places.filter { $0.moment != nil }.prefix(3)
        if !shown.isEmpty {
            let gutter = Space.half, count = CGFloat(max(shown.count, 2))
            let side = shown.count == 1 ? (width * 2 + gutter) / 3 : (width - gutter * (count - 1)) / count
            HStack(spacing: gutter) {
                ForEach(shown) { found in
                    if let moment = found.moment {
                        MomentPhoto(moment: moment, place: found.place.name, radius: shown.count == 1 ? Radius.photo : Radius.thumbnail)
                            .frame(width: side, height: side * 4 / 3)
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
}

struct TopPlacesPage: View {
    var month: RecapMonth
    var open: (RecapLink) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var photoWidth: CGFloat = 96

    var body: some View {
        RecapLayout {
            // Nowhere twice is no ranking.
            RecapHeadline(text: month.top.contains { $0.visitCount > 1 } ? "Most visited" : "Where you went")
                .accessibilityIdentifier("recap-top")
            VStack(alignment: .leading, spacing: Space.medium) {
                ForEach(month.top) { top in
                    Button { open(.place(top.id)) } label: {
                        HStack(spacing: Space.medium) {
                            Group {
                                if let moment = top.moment {
                                    MomentPhoto(moment: moment, place: top.place.name, radius: Radius.thumbnail)
                                } else {
                                    // Never photographed: what kind of place it is, in the photos' column.
                                    Image(systemName: top.place.category.symbol)
                                        .type(.title)
                                        .fontWeight(.light)
                                        .foregroundStyle(Color.secondaryInk)
                                        .frame(maxWidth: .infinity, minHeight: Row.height)
                                }
                            }
                            .frame(width: min(photoWidth, 132))
                            .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(top.place.name).fontWeight(.semibold).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                Facts(detail(top)).type(.sub).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Shows the place on the map")
                    .accessibilityIdentifier("recap-top-place")
                }
            }
        }
    }

    /// "3 visits · Mylapore"
    private func detail(_ top: RecapMonth.Top) -> [String?] {
        [RecapMonth.count(top.visitCount, "visit"), top.place.neighbourhood]
    }
}

struct AreasPage: View {
    var month: RecapMonth
    var isSeen: Bool
    var open: (RecapLink) -> Void

    var body: some View {
        RecapLayout {
            RecapFigure(number: month.areas.count, noun: "neighbourhood", isSeen: isSeen)
                .accessibilityIdentifier("recap-areas")
            FittingRows(items: month.areas) { area in
                Button { open(.area(AreaRef(city: area.city, name: area.name))) } label: {
                    FigureRow(name: area.name, figure: RecapMonth.count(area.visitCount, "visit"))
                }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows the neighbourhood")
                .accessibilityIdentifier("recap-area")
            }
        }
    }
}

struct StampsPage: View {
    var month: RecapMonth
    var isSeen: Bool
    var open: (RecapLink) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        RecapLayout {
            RecapFigure(number: month.stamps.count, noun: "stamp", isSeen: isSeen)
                .accessibilityIdentifier("recap-stamps")
            FittingRows(items: Array(month.stamps.enumerated()).map(Numbered.init)) { item in
                let words = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.medium))
                Button { open(.place(item.earned.place.id)) } label: {
                    HStack(spacing: Space.medium) {
                        StampMark(kind: item.earned.stamp.kind)
                            // Here the stamps are the picture. The mark is sized by the text
                            // size, so this draws it at about 46 pt whatever that is.
                            .dynamicTypeSize(.accessibility2)
                            .scaleEffect(month.stamps.count == 1 && !typeSize.isAccessibilitySize ? 2 : 1)
                            .frame(width: month.stamps.count == 1 && !typeSize.isAccessibilitySize ? 100 : nil, height: month.stamps.count == 1 && !typeSize.isAccessibilitySize ? 100 : nil)
                            .lands(isSeen, after: item.index)
                        words {
                            Text(item.earned.place.name)
                                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(item.earned.stamp.kind == .firstVisit ? "First visit" : "Regular").type(.sub)
                        }
                    }
                    .padding(.vertical, typeSize.isAccessibilitySize ? Space.row : 0)
                    .frame(minHeight: 72)
                    .contentShape(.rect)
                }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows the place on the map")
                .accessibilityIdentifier("recap-stamp")
            }
        }
    }

    private struct Numbered: Identifiable {
        var index: Int
        var earned: RecapMonth.Earned

        var id: String { earned.id }

        init(_ pair: (offset: Int, element: RecapMonth.Earned)) {
            index = pair.offset
            earned = pair.element
        }
    }
}

/// The one figure from the ledger. It stays on this iPhone, and says so.
struct CostPage: View {
    /// What it is the cost of.
    var title: String
    var spent: SpendingTotal
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        RecapLayout {
            if !typeSize.isAccessibilitySize { CatView(pose: .receipt).frame(maxWidth: 240) }
            VStack(alignment: .leading, spacing: Space.half) {
                Text(title).type(.title)
                // A total: it stands there and never counts up.
                Text(spent.confirmed.formatted())
                    .type(.display)
                    .monospacedDigit()
                    .shrinksToFit(.display)
                    .accessibilityIdentifier("recap-cost")
                if spent.awaiting.minorUnits > 0 {
                    Text("\(spent.awaiting.formatted()) awaiting").type(.sub).monospacedDigit()
                }
            }
            Label("Only you", systemImage: "lock")
                .type(.sub)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Only you")
                .accessibilityIdentifier("recap-private")
        }
    }
}
