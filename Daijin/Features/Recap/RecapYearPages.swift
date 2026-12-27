import DaijinCore
import SwiftUI

// The pages only a year can have. Each says one thing.

/// A few words, the one thing they are about, and a line of facts, under the
/// photo that goes with it.
private struct StatementPage: View {
    var lead: String
    var headline: String
    var facts: [String?]
    var moment: Moment?
    var width: CGFloat
    var open: (() -> Void)?
    var hint = ""

    var body: some View {
        RecapLayout {
            if let moment {
                MomentPhoto(moment: moment, place: headline)
                    // The page is about this one photo: as wide as the page, or as tall as the words leave it.
                    .frame(maxWidth: width, alignment: .leading)
                    .accessibilityHidden(true)
            }
            Group {
                if let open {
                    Button(action: open) { words }.buttonStyle(PressableStyle()).accessibilityHint(hint)
                } else {
                    words
                }
            }
            .layoutPriority(1)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Space.half) {
            Text(lead).type(.title)
            HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                RecapHeadline(text: headline).multilineTextAlignment(.leading)
                if open != nil {
                    Image(systemName: "chevron.right").font(TextRole.stamp.font).foregroundStyle(Color.secondaryInk).accessibilityHidden(true)
                }
            }
            Facts(facts).type(.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.trailing, Space.row)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Where the year began.
struct FirstVisitPage: View {
    var row: JournalRow
    var width: CGFloat
    var open: (RecapLink) -> Void

    var body: some View {
        StatementPage(
            lead: "The first visit", headline: row.placeName,
            facts: [row.visit.shownStart.formatted(.dateTime.day().month(.wide)), row.visit.note, row.place?.neighbourhood],
            moment: row.visit.moment, width: width, open: row.place.map { place in { open(.place(place.id)) } }, hint: "Shows the place on the map"
        )
        .accessibilityIdentifier("recap-first")
    }
}

struct ReturnedPage: View {
    var returned: YearRecap.Returned
    var width: CGFloat
    var open: (RecapLink) -> Void

    var body: some View {
        StatementPage(
            lead: "Gone back to most", headline: returned.place.name,
            facts: [RecapMonth.count(returned.visitCount, "visit"), returned.place.neighbourhood],
            moment: returned.moment, width: width, open: { open(.place(returned.place.id)) }, hint: "Shows the place on the map"
        )
        .accessibilityIdentifier("recap-returned")
    }
}

struct HomePage: View {
    var home: YearRecap.Home
    var width: CGFloat
    var open: (RecapLink) -> Void

    var body: some View {
        StatementPage(
            lead: "Your neighbourhood", headline: home.area,
            facts: [RecapMonth.count(home.visitCount, "visit"), RecapMonth.count(home.placeCount, "place")],
            moment: home.moment, width: width, open: { open(.area(AreaRef(city: home.city, name: home.area))) }, hint: "Shows the neighbourhood"
        )
        .accessibilityIdentifier("recap-home")
    }
}

/// The month with the most visits, among the others. A finger along the bars
/// reads each of them.
struct BusiestPage: View {
    var months: [RecapYear.Month]
    var busiest: Int
    /// Of the tallest bar.
    var height: CGFloat
    @State private var picked: Int?

    var body: some View {
        let shown = months[picked ?? busiest]
        RecapLayout {
            VStack(alignment: .leading, spacing: Space.half) {
                Text("Busiest month").type(.title).opacity(shown.id == busiest ? 1 : 0)
                RecapHeadline(text: shown.name)
                Text(RecapMonth.count(shown.visitCount, "visit")).type(.sub).monospacedDigit()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Busiest month, \(months[busiest].name), \(RecapMonth.count(months[busiest].visitCount, "visit"))")
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("recap-busiest")
            MonthBars(months: months, inFront: shown.id, height: height) { picked = $0 }
                // The tallest bar keeps off the words above it.
                .padding(.top, Space.large)
                .padding(.trailing, Space.row)
        }
        .sensoryFeedback(Haptic.selection, trigger: picked) { _, now in now != nil }
    }
}

/// Twelve bars, the one in front in ink.
private struct MonthBars: View {
    var months: [RecapYear.Month]
    var inFront: Int
    var height: CGFloat
    var pick: (Int?) -> Void
    @State private var width: CGFloat = 0

    var body: some View {
        let most = max(months.map(\.visitCount).max() ?? 1, 1)
        HStack(alignment: .bottom, spacing: Space.half) {
            ForEach(months) { month in
                VStack(spacing: Space.small) {
                    UnevenRoundedRectangle(topLeadingRadius: Radius.bar, topTrailingRadius: Radius.bar, style: .continuous)
                        .fill(month.id == inFront ? Tint.persimmon.color.gradient : Tint.iris.color.opacity(0.45).gradient)
                        // An empty month is a line on the ground, not a gap.
                        .frame(height: max(2, height * CGFloat(month.visitCount) / CGFloat(most)))
                    Text(month.letter)
                        .type(.stamp)
                        .foregroundStyle(month.id == inFront ? Color.primary : Color.secondaryInk)
                        // Twelve letters share the width, however large the text.
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minHeight: height, alignment: .bottom)
        .motion(Motion.quick, value: inFront)
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(SidewaysPan(moved: { pick(month(at: $0)) }, ended: { _ in pick(nil) }))
        .onTapGesture { spot in pick(month(at: spot)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Visits by month")
        .accessibilityValue(months.filter { $0.visitCount > 0 }.map { "\($0.name) \($0.visitCount)" }.joined(separator: ", "))
        .accessibilityIdentifier("recap-months")
    }

    private func month(at spot: CGPoint) -> Int? {
        guard width > 0, !months.isEmpty else { return nil }
        return min(max(Int(spot.x / width * CGFloat(months.count)), 0), months.count - 1)
    }
}

/// What was written down most.
struct DishPage: View {
    var dish: YearRecap.Dish
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        RecapLayout {
            if !typeSize.isAccessibilitySize { CatMotion(.sipCoffee).frame(maxWidth: 280) }
            VStack(alignment: .leading, spacing: Space.half) {
                Text("Had most").type(.title)
                RecapHeadline(text: dish.name.prefix(1).uppercased() + dish.name.dropFirst())
                Text(RecapMonth.count(dish.visitCount, "time")).type(.sub).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("recap-dish")
        }
    }
}

/// The year's photos, a few of every month, from January on.
struct WallPage: View {
    var photos: [Moment]
    /// How many the year has in all.
    var count: Int
    var width: CGFloat
    var isSeen: Bool

    var body: some View {
        // Four to a row where that fills whole rows, so a dozen fits every screen.
        let columns = photos.count % 4 == 0 ? 4 : 3
        let side = (width - Space.half * CGFloat(columns - 1)) / CGFloat(columns)
        RecapLayout {
            VStack(spacing: Space.half) {
                ForEach(0..<(photos.count + columns - 1) / columns, id: \.self) { row in
                    HStack(spacing: Space.half) {
                        ForEach(row * columns..<min((row + 1) * columns, photos.count), id: \.self) { index in
                            MomentPhoto(moment: photos[index], place: "", radius: Radius.thumbnail).frame(width: side, height: side * 4 / 3)
                        }
                    }
                }
            }
            .accessibilityHidden(true)
            RecapFigure(number: count, noun: "photo", isSeen: isSeen)
                .accessibilityIdentifier("recap-wall")
        }
    }
}

/// Who was at the same places most.
struct TogetherPage: View {
    var companion: YearRecap.Companion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        RecapLayout {
            if !typeSize.isAccessibilitySize { CatView(pose: .friendsTwo).frame(maxWidth: 320) }
            VStack(alignment: .leading, spacing: Space.half) {
                Text("Most often there too").type(.title)
                RecapHeadline(text: companion.name)
                Text(RecapMonth.count(companion.visitCount, "time")).type(.sub).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("recap-together")
        }
    }
}
