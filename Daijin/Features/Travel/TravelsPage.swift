import DaijinCore
import SwiftUI

/// The year's page of being away: the towns by name, as large as they are few,
/// a photo of each trip, and the trips to open.
struct TravelsPage: View {
    var year: RecapYear
    var width: CGFloat
    var open: (RecapLink) -> Void

    var body: some View {
        let covers = year.trips.compactMap(\.photos.first).prefix(PhotoSpread.most)
        RecapLayout {
            if !covers.isEmpty {
                PhotoSpread(isMirrored: true, gutter: Space.half) {
                    ForEach(covers) { photo in
                        MomentPhoto(moment: photo.moment, place: photo.place, radius: covers.count < 3 || photo.id == covers.first?.id ? Radius.photo : Radius.thumbnail)
                    }
                }
                .frame(width: width)
                .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: Space.half) {
                Text("Away").type(.title)
                RecapHeadline(text: headline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("recap-travels")
            if !year.trips.isEmpty {
                FittingRows(items: year.trips) { trip in
                    Button { open(.trip(trip.id)) } label: {
                        // The dates say which, where two trips went to one town.
                        PlaceLine(symbol: "suitcase", name: trip.name, detail: trip.facts.first, isStacked: true, tint: .sea)
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityHint("Opens the trip")
                    .accessibilityIdentifier("recap-trip")
                }
            }
        }
    }

    /// "Goa and Pondicherry", and "Goa, Hampi and 3 more" in a year of many.
    private var headline: String {
        let names = year.towns.map(\.name)
        guard names.count > 3 else { return TravelWords.list(names) }
        return "\(names[0]), \(names[1]) and \(names.count - 2) more"
    }
}
